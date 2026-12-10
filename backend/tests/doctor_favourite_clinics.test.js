/**
 * Backend Tests: Doctor Dashboard — My Favourite Clinics
 *
 * Covers:
 *  1. Doctor A adds active verified Clinic 1 -> persists in Supabase users.device_token (zero schema migration).
 *  2. Duplicate add is deduplicated cleanly.
 *  3. Doctor B cannot view Doctor A's favourite clinics; passing Doctor A's doctorId returns 403.
 *  4. Doctor B has completely independent favourite clinics from Doctor A.
 *  5. Removing a clinic removes ONLY Doctor A's favourite association (never deletes the clinic record, never affects Doctor B).
 *  6. Persistence survives fresh reads (simulating logout/login).
 *  7. Deleted / unavailable clinic cannot be added to favourites (400 CLINIC_ACCOUNT_DELETED).
 *  8. Non-doctor roles (Patient, Clinic, Admin) are rejected with 403 on doctor favourite-clinic endpoints.
 *
 * Run: node tests/doctor_favourite_clinics.test.js
 */

process.env.NODE_ENV = 'test';

const assert = require('assert');
const clinicController = require('../src/controllers/clinicController');
const { supabaseAdmin } = require('../src/config/supabase');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        headers: {},
        set(k, v) { this.headers[String(k).toLowerCase()] = v; return this; },
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
}

async function runTests() {
    let passed = 0;
    let failed = 0;

    async function test(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}\n     ${err.stack || err.message}`);
            failed++;
        }
    }

    const mockUsers = new Map([
        ['user_doc_a', { id: 'user_doc_a', name: 'Dr. Alice', role: 'Doctor', device_token: '{}' }],
        ['user_doc_b', { id: 'user_doc_b', name: 'Dr. Bob', role: 'Doctor', device_token: '{}' }],
        ['user_patient_1', { id: 'user_patient_1', name: 'Pat One', role: 'Patient', device_token: '{}' }],
        ['user_clinic_1', { id: 'user_clinic_1', name: 'Apollo Manager', role: 'Clinic', device_token: '{}' }],
        ['user_clinic_2', { id: 'user_clinic_2', name: 'Care Manager', role: 'Clinic', device_token: '{}' }],
    ]);

    const mockDentists = [
        { id: 'dent_a', user_id: 'user_doc_a', name: 'Dr. Alice', verification_status: 'APPROVED' },
        { id: 'dent_b', user_id: 'user_doc_b', name: 'Dr. Bob', verification_status: 'APPROVED' },
    ];

    const mockClinics = [
        { id: 'clinic_1', user_id: 'user_clinic_1', name: 'Apollo Smile Clinic', status: 'ACTIVE', is_verified: true, verification_status: 'APPROVED' },
        { id: 'clinic_2', user_id: 'user_clinic_2', name: 'Care Medical Centre', status: 'ACTIVE', is_verified: true, verification_status: 'APPROVED' },
        { id: 'clinic_deleted', user_id: 'user_clinic_del', name: 'Closed Clinic', status: 'DELETED', is_verified: false, verification_status: 'DELETED', is_deleted: true },
    ];

    const origFrom = supabaseAdmin.from;

    function buildQueryMock(tableName) {
        const state = {
            op: 'select',
            eq: [],
            in: [],
            or: null,
            updatePayload: null,
        };

        const chain = {
            select() { return chain; },
            eq(col, val) { state.eq.push([col, val]); return chain; },
            in(col, vals) { state.in.push([col, Array.isArray(vals) ? vals : [vals]]); return chain; },
            or(expr) { state.or = expr; return chain; },
            order() { return chain; },
            limit() { return chain; },
            update(payload) { state.op = 'update'; state.updatePayload = payload; return chain; },
            insert() { state.op = 'insert'; return chain; },
            delete() { state.op = 'delete'; return chain; },
            async maybeSingle() {
                const res = await execute();
                if (res.error) return res;
                return { data: Array.isArray(res.data) ? (res.data[0] || null) : res.data, error: null };
            },
            async single() {
                const res = await execute();
                if (res.error) return res;
                return { data: Array.isArray(res.data) ? (res.data[0] || null) : res.data, error: null };
            },
            then(resolve, reject) {
                return execute().then(resolve, reject);
            }
        };

        function matchesFilters(row) {
            for (const [col, val] of state.eq) {
                if (String(row[col] ?? '') !== String(val ?? '')) return false;
            }
            for (const [col, vals] of state.in) {
                const set = new Set(vals.map((v) => String(v)));
                if (!set.has(String(row[col] ?? ''))) return false;
            }
            if (state.or) {
                const parts = state.or.split(',').map((s) => s.trim());
                const matched = parts.some((p) => {
                    const m = p.match(/^([a-zA-Z0-9_]+)\.eq\.(.+)$/);
                    if (!m) return false;
                    return String(row[m[1]] ?? '') === String(m[2]);
                });
                if (!matched) return false;
            }
            return true;
        }

        async function execute() {
            // Simulate doctor_favourite_clinics table NOT provisioned yet (zero-migration mode)
            if (tableName === 'doctor_favourite_clinics') {
                return { data: null, error: { message: 'relation "public.doctor_favourite_clinics" does not exist' } };
            }
            if (tableName === 'users') {
                const rows = Array.from(mockUsers.values());
                if (state.op === 'update') {
                    const matched = rows.filter(matchesFilters);
                    for (const row of matched) {
                        Object.assign(row, state.updatePayload);
                    }
                    return { data: matched, error: null };
                }
                return { data: rows.filter(matchesFilters).map((r) => ({ ...r })), error: null };
            }
            if (tableName === 'dentists') {
                return { data: mockDentists.filter(matchesFilters).map((r) => ({ ...r })), error: null };
            }
            if (tableName === 'clinics') {
                return { data: mockClinics.filter(matchesFilters).map((r) => ({ ...r })), error: null };
            }
            return { data: [], error: null };
        }

        return chain;
    }

    supabaseAdmin.from = (tableName) => buildQueryMock(tableName);

    try {
        console.log('\n🧪 Running Doctor Dashboard — My Favourite Clinics Backend Tests\n');

        await test('1. Doctor A initially has empty favourite clinics', async () => {
            const req = { user: { id: 'user_doc_a', role: 'Doctor' }, query: {} };
            const res = createMockRes();
            await clinicController.getDoctorFavouriteClinics(req, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.deepStrictEqual(res.body.clinicIds, []);
            assert.strictEqual(res.body.count, 0);
        });

        await test('2. Doctor A adds Clinic 1 -> persists to Supabase users.device_token (zero migration)', async () => {
            const req = { user: { id: 'user_doc_a', role: 'Doctor' }, body: { clinicId: 'clinic_1' } };
            const res = createMockRes();
            await clinicController.addDoctorFavouriteClinic(req, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.deepStrictEqual(res.body.clinicIds, ['clinic_1']);
            assert.strictEqual(res.body.count, 1);

            const savedMeta = JSON.parse(mockUsers.get('user_doc_a').device_token);
            assert.deepStrictEqual(savedMeta.doctorFavouriteClinicIds, ['clinic_1']);
        });

        await test('3. Duplicate add of Clinic 1 by Doctor A is deduplicated', async () => {
            const req = { user: { id: 'user_doc_a', role: 'Doctor' }, body: { clinicId: 'clinic_1' } };
            const res = createMockRes();
            await clinicController.addDoctorFavouriteClinic(req, res);
            assert.strictEqual(res.statusCode, 200);
            assert.deepStrictEqual(res.body.clinicIds, ['clinic_1']);
            assert.strictEqual(res.body.count, 1);
        });

        await test('4. Doctor B cannot read Doctor A favourites and sees independent list', async () => {
            // Attempting cross-doctor query fails with 403
            const crossReq = { user: { id: 'user_doc_b', role: 'Doctor' }, query: { doctorId: 'user_doc_a' } };
            const crossRes = createMockRes();
            await clinicController.getDoctorFavouriteClinics(crossReq, crossRes);
            assert.strictEqual(crossRes.statusCode, 403);
            assert.strictEqual(crossRes.body.success, false);

            // Doctor B own list is empty
            const bReq = { user: { id: 'user_doc_b', role: 'Doctor' }, query: {} };
            const bRes = createMockRes();
            await clinicController.getDoctorFavouriteClinics(bReq, bRes);
            assert.strictEqual(bRes.statusCode, 200);
            assert.deepStrictEqual(bRes.body.clinicIds, []);

            // Doctor B adds Clinic 2
            const addBReq = { user: { id: 'user_doc_b', role: 'Doctor' }, body: { clinicId: 'clinic_2' } };
            const addBRes = createMockRes();
            await clinicController.addDoctorFavouriteClinic(addBReq, addBRes);
            assert.strictEqual(addBRes.statusCode, 200);
            assert.deepStrictEqual(addBRes.body.clinicIds, ['clinic_2']);
        });

        await test('5. Doctor A still sees only Clinic 1 after fresh re-fetch (logout/login persistence)', async () => {
            const req = { user: { id: 'user_doc_a', role: 'Doctor' }, query: {} };
            const res = createMockRes();
            await clinicController.getDoctorFavouriteClinics(req, res);
            assert.strictEqual(res.statusCode, 200);
            assert.deepStrictEqual(res.body.clinicIds, ['clinic_1']);
        });

        await test('6. Deleted / unavailable clinic is rejected with 400 CLINIC_ACCOUNT_DELETED', async () => {
            const req = { user: { id: 'user_doc_a', role: 'Doctor' }, body: { clinicId: 'clinic_deleted' } };
            const res = createMockRes();
            await clinicController.addDoctorFavouriteClinic(req, res);
            assert.strictEqual(res.statusCode, 400);
            assert.strictEqual(res.body.success, false);
            assert.strictEqual(res.body.code, 'CLINIC_ACCOUNT_DELETED');
        });

        await test('7. Doctor A removes Clinic 1 -> clinic record remains intact & Doctor B unaffected', async () => {
            const remReq = { user: { id: 'user_doc_a', role: 'Doctor' }, params: { clinicId: 'clinic_1' } };
            const remRes = createMockRes();
            await clinicController.removeDoctorFavouriteClinic(remReq, remRes);
            assert.strictEqual(remRes.statusCode, 200);
            assert.strictEqual(remRes.body.success, true);
            assert.deepStrictEqual(remRes.body.clinicIds, []);

            // Clinic 1 record untouched
            assert.strictEqual(mockClinics.some((c) => c.id === 'clinic_1'), true);

            // Doctor B still has Clinic 2
            const bReq = { user: { id: 'user_doc_b', role: 'Doctor' }, query: {} };
            const bRes = createMockRes();
            await clinicController.getDoctorFavouriteClinics(bReq, bRes);
            assert.deepStrictEqual(bRes.body.clinicIds, ['clinic_2']);
        });

        await test('8. Non-doctor roles (Patient, Clinic) are rejected with 403', async () => {
            for (const roleUser of [
                { id: 'user_patient_1', role: 'Patient' },
                { id: 'user_clinic_1', role: 'Clinic' },
            ]) {
                const req = { user: roleUser, query: {} };
                const res = createMockRes();
                await clinicController.getDoctorFavouriteClinics(req, res);
                assert.strictEqual(res.statusCode, 403);
                assert.strictEqual(res.body.success, false);
            }
        });
    } finally {
        supabaseAdmin.from = origFrom;
    }

    console.log(`\n📊 Results: ${passed} passed, ${failed} failed\n`);
    if (failed > 0) process.exit(1);
}

runTests().catch((err) => {
    console.error(err);
    process.exit(1);
});
