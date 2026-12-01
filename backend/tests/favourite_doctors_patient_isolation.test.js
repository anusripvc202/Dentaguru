const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_fav_docs_isolation_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

// Isolated in-memory patient_doctors & users/dentists store mirroring Supabase schema
const dbState = {
    users: [
        { id: 'pat-iso-A', name: 'Aarav Patel', email: 'aarav@gshealth.test', role: 'Patient', status: 'ACTIVE' },
        { id: 'pat-iso-B', name: 'Meera Iyer', email: 'meera@gshealth.test', role: 'Patient', status: 'ACTIVE' },
        { id: 'pat-iso-C', name: 'Rohan Verma', email: 'rohan@gshealth.test', role: 'Patient', status: 'ACTIVE' },
        { id: 'doc-user-1', name: 'Dr. Ananya Rao', email: 'ananya.doc@gshealth.test', role: 'Dentist', status: 'ACTIVE' },
    ],
    dentists: [
        { id: 'doc-1', user_id: 'doc-user-1', name: 'Dr. Ananya Rao' },
        { id: 'doc-2', user_id: 'doc-user-2', name: 'Dr. Vikram Sen' },
        { id: 'doc-3', user_id: 'doc-user-3', name: 'Dr. Kavitha Nair' },
    ],
    patient_doctors: [],
};

// Lightweight query builder matching supabaseAdmin calls in auth.js & Schemas.js
function makeQueryBuilder(table) {
    const filters = [];
    let pendingDelete = false;
    let pendingUpsert = null;
    let orderCol = null;
    let orderAsc = true;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'in') return f.vals.map(String).includes(String(row[f.col] ?? ''));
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
        if (pendingUpsert) {
            const payload = pendingUpsert;
            const existing = list.find(
                (r) => r.patient_id === payload.patient_id && r.doctor_id === payload.doctor_id
            );
            if (existing) {
                return { data: [existing], error: null };
            }
            const inserted = {
                id: `pd_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`,
                created_at: new Date().toISOString(),
                ...payload,
            };
            list.push(inserted);
            return { data: [inserted], error: null };
        }

        if (pendingDelete) {
            for (let i = list.length - 1; i >= 0; i--) {
                if (matches(list[i])) {
                    list.splice(i, 1);
                }
            }
            return { data: [], error: null };
        }

        let result = list.filter(matches).map((r) => ({ ...r }));
        if (orderCol) {
            result.sort((a, b) => {
                const av = String(a[orderCol] ?? '');
                const bv = String(b[orderCol] ?? '');
                return orderAsc ? av.localeCompare(bv) : bv.localeCompare(av);
            });
        }

        if (singleMode === 'maybeSingle' || singleMode === 'single') {
            return { data: result[0] || null, error: null };
        }
        return { data: result, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(col, val) { filters.push({ type: 'eq', col, val }); return builder; },
        in(col, vals) { filters.push({ type: 'in', col, vals }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        order(col, opts = {}) { orderCol = col; orderAsc = opts.ascending !== false; return builder; },
        upsert(payload) { pendingUpsert = payload; return builder; },
        delete() { pendingDelete = true; return builder; },
        maybeSingle() { return execute('maybeSingle'); },
        single() { return execute('single'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

const origSupabaseAdminFrom = supabaseConfig.supabaseAdmin.from.bind(supabaseConfig.supabaseAdmin);
supabaseConfig.supabaseAdmin.from = (table) => {
    if (table === 'patient_doctors' || table === 'dentists' || table === 'users') {
        return makeQueryBuilder(table);
    }
    return origSupabaseAdminFrom(table);
};

// Mock Supabase auth.getUser so local JWT fallback validates cleanly
const origGetUser = supabaseConfig.supabase.auth.getUser.bind(supabaseConfig.supabase.auth);
supabaseConfig.supabase.auth.getUser = async () => ({ data: { user: null }, error: { message: 'use jwt' } });

const app = require('../src/app');

function makeToken(user) {
    return jwt.sign({ id: user.id, email: user.email, role: user.role }, getJwtSecret(), { expiresIn: '1h' });
}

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

test('Favourite Doctors backend API enforces strict JWT auth, patient-level isolation across multiple patients, and safe per-patient deletion', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        const tokenA = makeToken(dbState.users[0]); // pat-iso-A
        const tokenB = makeToken(dbState.users[1]); // pat-iso-B
        const tokenC = makeToken(dbState.users[2]); // pat-iso-C
        const tokenDoctor = makeToken(dbState.users[3]); // Dentist

        // 1. Unauthenticated requests MUST be rejected with 401
        const unauthGet = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors?patientId=pat-iso-A' });
        assert.equal(unauthGet.status, 401);

        const unauthPost = await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-doctors', body: { patientId: 'pat-iso-A', doctorId: 'doc-1' } });
        assert.equal(unauthPost.status, 401);

        // 2. Non-patient role (Doctor) MUST be rejected with 403
        const docGet = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenDoctor });
        assert.equal(docGet.status, 403);

        // 3. Patient A adds Doctor 1 and Doctor 2 (patientId derived from JWT req.user.id)
        const addA1 = await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-doctors', token: tokenA, body: { doctorId: 'doc-1' } });
        assert.equal(addA1.status, 200);
        const addA2 = await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-doctors', token: tokenA, body: { doctorId: 'doc-2' } });
        assert.equal(addA2.status, 200);

        const getA = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenA });
        assert.equal(getA.status, 200);
        assert.equal(getA.body.patientId, 'pat-iso-A');
        assert.deepEqual([...getA.body.doctorIds].sort(), ['doc-1', 'doc-2']);

        // 4. Patient B opens My Favourite Doctors -> MUST be empty (NEVER sees Patient A's doctors)
        const getBInitial = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenB });
        assert.equal(getBInitial.status, 200);
        assert.equal(getBInitial.body.patientId, 'pat-iso-B');
        assert.deepEqual(getBInitial.body.doctorIds, []);

        // 5. Patient B trying to access or mutate Patient A's favourites via query/body spoofing -> 403 Forbidden
        const spoofGet = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors?patientId=pat-iso-A', token: tokenB });
        assert.equal(spoofGet.status, 403);

        const spoofPost = await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-doctors', token: tokenB, body: { patientId: 'pat-iso-A', doctorId: 'doc-3' } });
        assert.equal(spoofPost.status, 403);

        const spoofDel = await requestJson(server, { method: 'DELETE', path: '/api/v1/patient/my-doctors/doc-1?patientId=pat-iso-A', token: tokenB });
        assert.equal(spoofDel.status, 403);

        // 6. Patient B adds Doctor 2 and Doctor 3 -> each patient sees ONLY their own list
        await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-doctors', token: tokenB, body: { doctorId: 'doc-2' } });
        await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-doctors', token: tokenB, body: { doctorId: 'doc-3' } });

        const getA2 = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenA });
        const getB2 = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenB });
        const getC = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenC });

        assert.deepEqual([...getA2.body.doctorIds].sort(), ['doc-1', 'doc-2']);
        assert.deepEqual([...getB2.body.doctorIds].sort(), ['doc-2', 'doc-3']);
        assert.deepEqual(getC.body.doctorIds, []);

        // 7. Patient A removes Doctor 2 -> removes ONLY for Patient A; Patient B STILL has Doctor 2 & Doctor 3
        const delA2 = await requestJson(server, { method: 'DELETE', path: '/api/v1/patient/my-doctors/doc-2', token: tokenA });
        assert.equal(delA2.status, 200);

        const getAFinal = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenA });
        const getBFinal = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenB });

        assert.deepEqual(getAFinal.body.doctorIds, ['doc-1']);
        assert.deepEqual([...getBFinal.body.doctorIds].sort(), ['doc-2', 'doc-3']);
    } finally {
        supabaseConfig.supabaseAdmin.from = origSupabaseAdminFrom;
        supabaseConfig.supabase.auth.getUser = origGetUser;
        await new Promise((resolve) => server.close(resolve));
    }
});
