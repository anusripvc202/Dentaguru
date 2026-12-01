const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_doc_reg_optional_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');
const {
    validateOptionalDoctorRegistrationFields,
    validateDoctorRegistrationClinicFields
} = require('../src/utils/doctorClinicLocationHelper');

const dbState = {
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
                const m = clause.trim().match(/^(\w+)\.eq\.(.+)$/);
                if (!m) return false;
                return String(row[m[1]] ?? '') === m[2];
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
                    id: item.id || `aaaaaaaa-bbbb-4ccc-8ddd-${hex}`,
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
    if (['users', 'dentists', 'clinics', 'notifications'].includes(table)) {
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

test('1. validateOptionalDoctorRegistrationFields enforces all 4 mandatory fields + City, allows all 6 optional fields empty, validates entered optional values, and keeps Clinic Registration strict', () => {
    const validBase = {
        name: 'Dr. Kavitha Rao',
        specialty: 'Cardiology',
        qualification: 'MBBS, MD',
        languages: ['English', 'Telugu'],
        city: 'Hyderabad',
    };

    // All 4 mandatory fields + City completed, all 6 optional fields omitted -> valid with null coordinates & null experienceYears
    const minimal = validateOptionalDoctorRegistrationFields(validBase);
    assert.equal(minimal.ok, true);
    assert.equal(minimal.name, 'Dr. Kavitha Rao');
    assert.equal(minimal.specialty, 'Cardiology');
    assert.equal(minimal.qualification, 'MBBS, MD');
    assert.deepEqual(minimal.languages, ['English', 'Telugu']);
    assert.equal(minimal.clinicName, '');
    assert.equal(minimal.clinicAddress, '');
    assert.equal(minimal.state, '');
    assert.equal(minimal.pincode, '');
    assert.equal(minimal.experienceYears, null);
    assert.equal(minimal.latitude, null);
    assert.equal(minimal.longitude, null);

    // Each of the 4 mandatory fields missing -> rejected
    const noName = validateOptionalDoctorRegistrationFields({ ...validBase, name: '   ' });
    assert.equal(noName.ok, false);
    assert.match(noName.message, /doctor name/i);

    const noSpec = validateOptionalDoctorRegistrationFields({ ...validBase, specialty: '' });
    assert.equal(noSpec.ok, false);
    assert.match(noSpec.message, /speciality/i);

    const noLangs = validateOptionalDoctorRegistrationFields({ ...validBase, languages: [] });
    assert.equal(noLangs.ok, false);
    assert.match(noLangs.message, /language/i);

    const noQual = validateOptionalDoctorRegistrationFields({ ...validBase, qualification: '' });
    assert.equal(noQual.ok, false);
    assert.match(noQual.message, /qualification/i);

    // Missing required City -> rejected
    const noCity = validateOptionalDoctorRegistrationFields({ ...validBase, city: '' });
    assert.equal(noCity.ok, false);

    // Invalid optional pincode -> rejected
    const badPin = validateOptionalDoctorRegistrationFields({ ...validBase, pincode: '500' });
    assert.equal(badPin.ok, false);

    // Invalid optional experience years -> rejected
    const badExp = validateOptionalDoctorRegistrationFields({ ...validBase, experienceYears: 85 });
    assert.equal(badExp.ok, false);

    // Partial coordinates (lat without lng) -> rejected
    const halfCoord = validateOptionalDoctorRegistrationFields({ ...validBase, latitude: 17.385 });
    assert.equal(halfCoord.ok, false);

    // Clinic registration helper remains strictly required (unchanged)
    const strictClinic = validateDoctorRegistrationClinicFields({ city: 'Hyderabad' });
    assert.equal(strictClinic.ok, false);
});

test('2. Doctor registration enforces 4 mandatory fields, allows 0 / partial / all 6 optional fields without hardcoded coordinates, and preserves saved profile data on edit', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        // Scenario A: All 4 mandatory fields completed & ALL 6 optional fields empty
        const minRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: 'Dr. Aarav Minimal',
                email: 'aarav.min@gshealth.test',
                phone: '9876500011',
                role: 'Dentist',
                specialty: 'Cardiology',
                qualification: 'MD Cardiology',
                languages: ['English', 'Hindi'],
                city: 'Hyderabad',
            },
        });
        assert.equal(minRes.status, 201, `Expected 201, got ${minRes.status}: ${JSON.stringify(minRes.body)}`);
        const savedMinUser = dbState.users.find((u) => u.id === minRes.body.user.id);
        const savedMinDoc = dbState.dentists.find((d) => d.user_id === minRes.body.user.id);
        assert.ok(savedMinUser);
        assert.ok(savedMinDoc);
        assert.equal(savedMinUser.name, 'Dr. Aarav Minimal');
        assert.deepEqual(savedMinUser.languages, ['English', 'Hindi']);
        assert.equal(savedMinDoc.qualifications, 'MD Cardiology');
        assert.equal(savedMinDoc.clinic_id ?? null, null);
        assert.equal(savedMinDoc.clinic_name || '', '');
        assert.equal(savedMinDoc.clinic_address || '', '');
        assert.equal(savedMinDoc.state || '', '');
        assert.equal(savedMinDoc.pincode || '', '');
        assert.equal(savedMinDoc.experience_years ?? 0, 0);
        assert.equal(savedMinDoc.latitude ?? null, null);
        assert.equal(savedMinDoc.longitude ?? null, null);

        // Scenario B: All 4 mandatory fields + ONLY SOME optional fields (Clinic Name + Experience, no Address/State/Pincode/Map)
        const partialRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: 'Dr. Meera Partial',
                email: 'meera.partial@gshealth.test',
                phone: '9876500022',
                role: 'Dentist',
                specialty: 'Dermatology',
                qualification: 'MBBS, MD Dermatology',
                languages: ['English', 'Kannada'],
                city: 'Bengaluru',
                clinicName: 'Meera Skin Studio',
                experienceYears: 8,
            },
        });
        assert.equal(partialRes.status, 201, `Expected 201, got ${partialRes.status}: ${JSON.stringify(partialRes.body)}`);
        const savedPartialDoc = dbState.dentists.find((d) => d.user_id === partialRes.body.user.id);
        assert.equal(savedPartialDoc.clinic_name, 'Meera Skin Studio');
        assert.equal(savedPartialDoc.experience_years, 8);
        assert.equal(savedPartialDoc.pincode || '', '');
        assert.equal(savedPartialDoc.latitude ?? null, null);
        assert.equal(savedPartialDoc.longitude ?? null, null);

        // Scenario C: All mandatory + ALL optional fields completed (including valid map coordinates)
        const fullRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: 'Dr. Vikram Full',
                email: 'vikram.full@gshealth.test',
                phone: '9876500033',
                role: 'Dentist',
                specialty: 'Orthodontics',
                qualification: 'MDS Orthodontics',
                languages: ['English', 'Marathi', 'Hindi'],
                city: 'Mumbai',
                clinicName: 'Vikram Dental Care',
                clinicAddress: 'Linking Road, Bandra West',
                state: 'Maharashtra',
                pincode: '400050',
                experienceYears: 12,
                latitude: 19.0607,
                longitude: 72.8362,
            },
        });
        assert.equal(fullRes.status, 201, `Expected 201, got ${fullRes.status}: ${JSON.stringify(fullRes.body)}`);
        const savedFullDoc = dbState.dentists.find((d) => d.user_id === fullRes.body.user.id);
        assert.equal(savedFullDoc.clinic_name, 'Vikram Dental Care');
        assert.equal(savedFullDoc.clinic_address, 'Linking Road, Bandra West');
        assert.equal(savedFullDoc.state, 'Maharashtra');
        assert.equal(savedFullDoc.pincode, '400050');
        assert.equal(savedFullDoc.experience_years, 12);
        assert.equal(savedFullDoc.latitude, 19.0607);
        assert.equal(savedFullDoc.longitude, 72.8362);

        // Scenario D: Missing each mandatory field individually -> 400 Bad Request
        const missingNameRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: '   ',
                phone: '9876500041',
                role: 'Dentist',
                specialty: 'Cardiology',
                qualification: 'MBBS, MD',
                languages: ['English'],
                city: 'Hyderabad',
            },
        });
        assert.equal(missingNameRes.status, 400);
        assert.match(missingNameRes.body.message || '', /doctor name/i);

        const missingSpecialtyRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: 'Dr. Missing Spec',
                phone: '9876500042',
                role: 'Dentist',
                specialty: '',
                qualification: 'MBBS, MD',
                languages: ['English'],
                city: 'Hyderabad',
            },
        });
        assert.equal(missingSpecialtyRes.status, 400);
        assert.match(missingSpecialtyRes.body.message || '', /speciality/i);

        const missingLanguagesRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: 'Dr. Missing Lang',
                phone: '9876500043',
                role: 'Dentist',
                specialty: 'Cardiology',
                qualification: 'MBBS, MD',
                languages: [],
                city: 'Hyderabad',
            },
        });
        assert.equal(missingLanguagesRes.status, 400);
        assert.match(missingLanguagesRes.body.message || '', /language/i);

        const missingQualificationRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: 'Dr. Missing Qual',
                phone: '9876500044',
                role: 'Dentist',
                specialty: 'Cardiology',
                qualification: '   ',
                languages: ['English'],
                city: 'Hyderabad',
            },
        });
        assert.equal(missingQualificationRes.status, 400);
        assert.match(missingQualificationRes.body.message || '', /qualification/i);

        // Scenario E: Edit existing doctor profile (partial update) -> preserves all saved clinic/location/experience data
        const docToken = jwt.sign(
            { id: fullRes.body.user.id, email: 'vikram.full@gshealth.test', role: 'DOCTOR' },
            getJwtSecret(),
            { expiresIn: '1h' }
        );
        const editRes = await requestJson(server, {
            method: 'PUT',
            path: `/api/v1/doctors/${savedFullDoc.id}/profile`,
            token: docToken,
            body: {
                bio: 'Specialist in invisible aligners and orthodontics.',
                consultationFee: '₹700',
            },
        });
        assert.equal(editRes.status, 200, `Expected 200, got ${editRes.status}: ${JSON.stringify(editRes.body)}`);
        const afterEditDoc = dbState.dentists.find((d) => d.id === savedFullDoc.id);
        assert.equal(afterEditDoc.bio, 'Specialist in invisible aligners and orthodontics.');
        assert.equal(afterEditDoc.clinic_name, 'Vikram Dental Care');
        assert.equal(afterEditDoc.clinic_address, 'Linking Road, Bandra West');
        assert.equal(afterEditDoc.state, 'Maharashtra');
        assert.equal(afterEditDoc.pincode, '400050');
        assert.equal(afterEditDoc.experience_years, 12);
        assert.equal(afterEditDoc.latitude, 19.0607);
        assert.equal(afterEditDoc.longitude, 72.8362);
    } finally {
        supabaseConfig.supabaseAdmin.from = origFrom;
        supabaseConfig.supabase.auth.getUser = origGetUser;
        await new Promise((resolve) => server.close(resolve));
    }
});
