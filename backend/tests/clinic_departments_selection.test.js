const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_clinic_departments_selection_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    clinicUser: 'd1000000-0000-4000-8000-000000000001',
    clinic: 'e1000000-0000-4000-8000-000000000001',
};

const dbState = {
    medical_specialties: [
        { id: 'spec-ortho', code: 'ORTHO', name: 'Orthopedics', department: 'Department of Orthopedics', is_active: true },
        { id: 'spec-cardio', code: 'CARDIO', name: 'Cardiology', department: 'Department of Cardiology', is_active: true },
        { id: 'spec-derm', code: 'DERM', name: 'dermatology', department: 'Department of Dermatology', is_active: true },
        { id: 'spec-uro', code: 'URO', name: 'Urology', department: 'Department of Urology', is_active: true },
        { id: 'spec-dental', code: 'DENTAL', name: 'Dentistry', department: 'Department of Dentistry', is_active: true },
    ],
    users: [],
    clinics: [],
    dentists: [],
    notifications: [],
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
                if (m[2] === 'ilike') return String(row[m[1]] ?? '').toLowerCase() === m[3].toLowerCase();
                return String(row[m[1]] ?? '') === m[3];
            });
        }
        return true;
    });

    const hydrate = (row) => {
        const clone = { ...row };
        if (table === 'clinics' && row.user_id) {
            const owner = dbState.users.find((u) => u.id === row.user_id);
            if (owner) clone.users = { ...owner };
        }
        return clone;
    };

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        if (pendingInsert) {
            const items = Array.isArray(pendingInsert) ? pendingInsert : [pendingInsert];
            const inserted = items.map((item, idx) => {
                const n = list.length + idx + 1;
                const hex = String(n).padStart(12, '0');
                const row = {
                    id: item.id || `f0000000-0000-4000-8000-${hex}`,
                    created_at: new Date().toISOString(),
                    ...item,
                };
                list.push(row);
                return hydrate(row);
            });
            return { data: singleMode ? (inserted[0] || null) : inserted, error: null };
        }
        if (pendingUpdate) {
            const updated = [];
            for (const row of list) {
                if (matches(row)) {
                    Object.assign(row, pendingUpdate);
                    updated.push(hydrate(row));
                }
            }
            return { data: singleMode ? (updated[0] || null) : updated, error: null };
        }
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
        insert(payload) { pendingInsert = payload; return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        single() { return execute('single'); },
        maybeSingle() { return execute('maybeSingle'); },
        then(resolve, reject) { return execute().then(resolve, reject); },
    };
    return builder;
}

const mockClient = {
    from: (table) => makeQueryBuilder(table),
    auth: {
        admin: {
            createUser: async () => ({ data: { user: { id: IDS.clinicUser } }, error: null }),
            updateUserById: async () => ({ data: { user: { id: IDS.clinicUser } }, error: null }),
            listUsers: async () => ({ data: { users: [] }, error: null }),
        },
    },
};

supabaseConfig.supabaseAdmin = mockClient;
supabaseConfig.supabase = mockClient;

const app = require('../src/app');

function signToken(payload) {
    return jwt.sign(payload, getJwtSecret(), { expiresIn: '1h' });
}

async function apiRequest(server, { method = 'GET', path, token, body }) {
    const addr = server.address();
    const payloadStr = body !== undefined ? JSON.stringify(body) : null;
    return new Promise((resolve, reject) => {
        const req = http.request({
            hostname: '127.0.0.1',
            port: addr.port,
            path,
            method,
            headers: {
                ...(token ? { Authorization: `Bearer ${token}` } : {}),
                ...(payloadStr !== null ? {
                    'Content-Type': 'application/json',
                    'Content-Length': Buffer.byteLength(payloadStr),
                } : {}),
            },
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
        if (payloadStr !== null) req.write(payloadStr);
        req.end();
    });
}

let server;

test.before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
});

test.after(async () => {
    if (server) {
        await new Promise((resolve) => server.close(resolve));
    }
});

test('1. GET /api/v1/specialties returns all departments in strict A–Z case-insensitive order and places newly added departments alphabetically', async () => {
    const res1 = await apiRequest(server, { path: '/api/v1/specialties?activeOnly=true' });
    assert.equal(res1.status, 200);
    const names1 = (res1.body.specialties || []).map((s) => s.name);
    assert.ok(names1.length >= 5);

    const expectedSorted1 = [...names1].sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()));
    assert.deepEqual(names1, expectedSorted1, 'Departments must be sorted A–Z case-insensitively');

    // No duplicates
    const lowerSet = new Set(names1.map((n) => n.toLowerCase()));
    assert.equal(lowerSet.size, names1.length, 'Departments must not contain duplicates');

    // Dynamically add a new department starting with 'A' and verify it sorts first automatically
    dbState.medical_specialties.push({
        id: 'spec-allergy',
        code: 'ALLERGY',
        name: 'Allergy & Immunology',
        department: 'Department of Allergy & Immunology',
        is_active: true,
    });
    const res2 = await apiRequest(server, { path: '/api/v1/specialties?activeOnly=true' });
    assert.equal(res2.status, 200);
    const names2 = (res2.body.specialties || []).map((s) => s.name);
    assert.equal(names2[0], 'Allergy & Immunology', 'Newly added department must automatically appear in A–Z position');

    // Search filter keeps A–Z order and returns empty for non-matching query
    const searchRes = await apiRequest(server, { path: '/api/v1/specialties?search=cardio' });
    assert.equal(searchRes.status, 200);
    assert.ok(searchRes.body.specialties.some((s) => s.name.toLowerCase() === 'cardiology'));

    const emptySearch = await apiRequest(server, { path: '/api/v1/specialties?search=zzzznonexistent' });
    assert.equal(emptySearch.status, 200);
    assert.equal(emptySearch.body.specialties.length, 0);
});

test('2. Clinic Registration saves selected departmentIds against Clinic ID without duplicating department masterdata', async () => {
    const masterCountBefore = dbState.medical_specialties.length;

    const regRes = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/auth/register',
        body: {
            name: 'Harmony Multispeciality Clinic',
            clinicName: 'Harmony Multispeciality Clinic',
            clinicAddress: 'Plot 42, Jubilee Hills',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500033',
            latitude: 17.4326,
            longitude: 78.4071,
            phone: '9123456780',
            email: 'harmony@gshealth.test',
            role: 'Clinic',
            departmentIds: ['spec-uro', 'spec-cardio', 'spec-dental'],
            departments: ['Urology', 'Cardiology', 'Dentistry'],
            certificateFileBase64: Buffer.from('%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF').toString('base64'),
            certificateFileName: 'dmho_harmony.pdf',
            certificateMimeType: 'application/pdf',
        },
    });
    assert.equal(regRes.status, 201, `Expected 201, got ${regRes.status}: ${JSON.stringify(regRes.body)}`);
    assert.equal(regRes.body.success, true);

    const regUser = regRes.body.user;
    assert.ok(regUser.clinicId, 'Clinic ID must be returned');
    assert.deepEqual(regUser.departments, ['Cardiology', 'Dentistry', 'Urology']);
    assert.ok(regUser.departmentIds.includes('spec-cardio'));
    assert.ok(regUser.departmentIds.includes('spec-dental'));
    assert.ok(regUser.departmentIds.includes('spec-uro'));

    // Zero duplicate department masterdata created!
    assert.equal(dbState.medical_specialties.length, masterCountBefore);

    // Persisted in GET /api/v1/clinics (simulating re-login / other device)
    const clinicListRes = await apiRequest(server, {
        path: '/api/v1/clinics',
        token: regRes.body.accessToken,
    });
    assert.equal(clinicListRes.status, 200);
    const savedClinic = (clinicListRes.body.clinics || []).find((c) => c.id === regUser.clinicId);
    assert.ok(savedClinic);
    assert.deepEqual(savedClinic.departments, ['Cardiology', 'Dentistry', 'Urology']);

    // Edit Clinic Details: add Orthopedics, deselect Urology, keep Cardiology & Dentistry
    const editRes = await apiRequest(server, {
        method: 'PUT',
        path: `/api/v1/clinics/${regUser.clinicId}`,
        token: regRes.body.accessToken,
        body: {
            clinicName: 'Harmony Multispeciality Clinic',
            location: 'Plot 42, Jubilee Hills',
            departmentIds: ['spec-ortho', 'spec-cardio', 'spec-dental'],
            departments: ['Orthopedics', 'Cardiology', 'Dentistry'],
        },
    });
    assert.equal(editRes.status, 200);
    assert.deepEqual(editRes.body.clinic.departments, ['Cardiology', 'Dentistry', 'Orthopedics']);
    assert.ok(!editRes.body.clinic.departments.includes('Urology'), 'Deselected department must be removed');
    assert.ok(editRes.body.clinic.departmentIds.includes('spec-ortho'));

    // Updating only clinic location WITHOUT sending departments preserves existing department selections
    const locOnlyRes = await apiRequest(server, {
        method: 'PUT',
        path: `/api/v1/clinics/${regUser.clinicId}`,
        token: regRes.body.accessToken,
        body: {
            clinicName: 'Harmony Multispeciality Clinic',
            location: 'Plot 45, Road 10, Jubilee Hills',
        },
    });
    assert.equal(locOnlyRes.status, 200);
    assert.deepEqual(locOnlyRes.body.clinic.departments, ['Cardiology', 'Dentistry', 'Orthopedics']);
});
