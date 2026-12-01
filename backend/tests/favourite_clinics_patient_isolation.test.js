const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_fav_clinics_isolation_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const dbState = {
    tablePatientClinicsMissing: false,
    users: [
        { id: 'pat-cli-A', name: 'Ananya Sharma', email: 'ananya@gshealth.test', role: 'Patient', status: 'ACTIVE', device_token: '{"age":"29"}' },
        { id: 'pat-cli-B', name: 'Karthik Reddy', email: 'karthik@gshealth.test', role: 'Patient', status: 'ACTIVE', device_token: '{"age":"35"}' },
        { id: 'doc-cli-1', name: 'Dr. Priya Nair', email: 'priya.doc@gshealth.test', role: 'Dentist', status: 'ACTIVE', device_token: null },
    ],
    clinics: [
        { id: 'clinic-1', user_id: 'clinic-user-1', clinic_name: 'GS Heart & Care Clinic', city: 'Hyderabad', district: 'Hyderabad' },
        { id: 'clinic-2', user_id: 'clinic-user-2', clinic_name: 'Smile Craft Dental Centre', city: 'Bengaluru', district: 'Bengaluru Urban' },
        { id: 'clinic-3', user_id: 'clinic-user-3', clinic_name: 'Apollo Wellness Hub', city: 'Chennai', district: 'Chennai' },
    ],
    patient_clinics: [],
    patient_doctors: [
        { id: 'pd-existing-1', patient_id: 'pat-cli-A', doctor_id: 'doc-keep-1', created_at: '2026-11-30T10:00:00Z' },
    ],
};

function makeQueryBuilder(table) {
    const filters = [];
    let pendingDelete = false;
    let pendingUpsert = null;
    let pendingUpdate = null;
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
        if (table === 'patient_clinics' && dbState.tablePatientClinicsMissing) {
            return {
                data: null,
                error: { code: 'PGRST205', message: "Could not find the table 'public.patient_clinics' in the schema cache" },
            };
        }

        const list = dbState[table] || [];

        if (pendingUpsert) {
            const payload = pendingUpsert;
            const keyField = table === 'patient_clinics' ? 'clinic_id' : 'doctor_id';
            const existing = list.find(
                (r) => r.patient_id === payload.patient_id && r[keyField] === payload[keyField]
            );
            if (existing) {
                return { data: [existing], error: null };
            }
            const inserted = {
                id: `pc_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`,
                created_at: new Date().toISOString(),
                ...payload,
            };
            list.push(inserted);
            return { data: [inserted], error: null };
        }

        if (pendingUpdate) {
            const updated = [];
            for (const row of list) {
                if (matches(row)) {
                    Object.assign(row, pendingUpdate);
                    updated.push({ ...row });
                }
            }
            return { data: updated, error: null };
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
        update(payload) { pendingUpdate = payload; return builder; },
        delete() { pendingDelete = true; return builder; },
        maybeSingle() { return execute('maybeSingle'); },
        single() { return execute('single'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

const origSupabaseAdminFrom = supabaseConfig.supabaseAdmin.from.bind(supabaseConfig.supabaseAdmin);
supabaseConfig.supabaseAdmin.from = (table) => {
    if (['patient_clinics', 'patient_doctors', 'clinics', 'dentists', 'users'].includes(table)) {
        return makeQueryBuilder(table);
    }
    return origSupabaseAdminFrom(table);
};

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

test('Favourite Clinics backend API enforces JWT auth, patient isolation across Patient A & B, duplicate prevention, safe removal without deleting clinic, and works both with patient_clinics table and pre-migration JSON fallback', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        const tokenA = makeToken(dbState.users[0]);
        const tokenB = makeToken(dbState.users[1]);
        const tokenDoc = makeToken(dbState.users[2]);

        // Run identical isolation verification in BOTH primary table mode AND pre-migration JSON fallback mode
        for (const mode of ['primary_patient_clinics_table', 'pre_migration_user_json_fallback']) {
            dbState.tablePatientClinicsMissing = (mode === 'pre_migration_user_json_fallback');
            dbState.patient_clinics.length = 0;
            dbState.users[0].device_token = '{"age":"29"}';
            dbState.users[1].device_token = '{"age":"35"}';

            // 1. Auth & Role Guards
            const unauth = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics' });
            assert.equal(unauth.status, 401);

            const docBlocked = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics', token: tokenDoc });
            assert.equal(docBlocked.status, 403);

            // 2. Patient A adds Clinic 1 (twice to verify duplicate prevention) and Clinic 2
            const addA1 = await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-clinics', token: tokenA, body: { clinicId: 'clinic-1' } });
            assert.equal(addA1.status, 200);
            const addA1Dup = await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-clinics', token: tokenA, body: { clinicId: 'clinic-1' } });
            assert.equal(addA1Dup.status, 200);
            const addA2 = await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-clinics', token: tokenA, body: { clinicId: 'clinic-2' } });
            assert.equal(addA2.status, 200);

            const getA = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics', token: tokenA });
            assert.equal(getA.status, 200);
            assert.equal(getA.body.patientId, 'pat-cli-A');
            assert.deepEqual([...getA.body.clinicIds].sort(), ['clinic-1', 'clinic-2']);

            // Verify existing user profile metadata ('age': '29') was preserved in fallback mode
            if (dbState.tablePatientClinicsMissing) {
                const parsedMeta = JSON.parse(dbState.users[0].device_token);
                assert.equal(parsedMeta.age, '29');
            }

            // 3. Patient B sees empty list and CANNOT spoof Patient A
            const getBEmpty = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics', token: tokenB });
            assert.equal(getBEmpty.status, 200);
            assert.deepEqual(getBEmpty.body.clinicIds, []);

            const spoofGet = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics?patientId=pat-cli-A', token: tokenB });
            assert.equal(spoofGet.status, 403);
            const spoofPost = await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-clinics', token: tokenB, body: { patientId: 'pat-cli-A', clinicId: 'clinic-3' } });
            assert.equal(spoofPost.status, 403);
            const spoofDel = await requestJson(server, { method: 'DELETE', path: '/api/v1/patient/my-clinics/clinic-1?patientId=pat-cli-A', token: tokenB });
            assert.equal(spoofDel.status, 403);

            // 4. Patient B adds Clinic 2 & Clinic 3 -> both patients have separate lists
            await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-clinics', token: tokenB, body: { clinicId: 'clinic-2' } });
            await requestJson(server, { method: 'POST', path: '/api/v1/patient/my-clinics', token: tokenB, body: { clinicId: 'clinic-3' } });

            const getA2 = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics', token: tokenA });
            const getB2 = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics', token: tokenB });
            assert.deepEqual([...getA2.body.clinicIds].sort(), ['clinic-1', 'clinic-2']);
            assert.deepEqual([...getB2.body.clinicIds].sort(), ['clinic-2', 'clinic-3']);

            // 5. Patient A removes Clinic 2 -> removes ONLY Patient A's association; Patient B unaffected; Clinic 2 record preserved!
            const delA2 = await requestJson(server, { method: 'DELETE', path: '/api/v1/patient/my-clinics/clinic-2', token: tokenA });
            assert.equal(delA2.status, 200);

            const getAFinal = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics', token: tokenA });
            const getBFinal = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-clinics', token: tokenB });
            assert.deepEqual(getAFinal.body.clinicIds, ['clinic-1']);
            assert.deepEqual([...getBFinal.body.clinicIds].sort(), ['clinic-2', 'clinic-3']);
            assert.equal(dbState.clinics.some((c) => c.id === 'clinic-2'), true, 'Clinic record itself must never be deleted');

            // 6. Existing Favourite Doctors unaffected
            const getDocsA = await requestJson(server, { method: 'GET', path: '/api/v1/patient/my-doctors', token: tokenA });
            assert.equal(getDocsA.status, 200);
            assert.deepEqual(getDocsA.body.doctorIds, ['doc-keep-1']);
        }
    } finally {
        supabaseConfig.supabaseAdmin.from = origSupabaseAdminFrom;
        supabaseConfig.supabase.auth.getUser = origGetUser;
        await new Promise((resolve) => server.close(resolve));
    }
});
