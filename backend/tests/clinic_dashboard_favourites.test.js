const assert = require('assert');
const jwt = require('jsonwebtoken');

process.env.JWT_SECRET = process.env.JWT_SECRET || 'clinic-fav-test-secret-0123456789';
process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://isolated-unit-test.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'isolated-unit-test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'isolated-unit-test-service-role-key';

const { supabaseAdmin } = require('../src/config/supabase');
const Schemas = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');
const { authenticateJWT } = require('../src/middleware/auth');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
}

async function runHandler(handler, req) {
    const res = createMockRes();
    let passedAuth = false;
    await authenticateJWT(req, res, () => { passedAuth = true; });
    if (!passedAuth) return res;
    await handler(req, res);
    return res;
}

function signToken(user) {
    return jwt.sign({ id: user.id, role: user.role, email: user.email }, process.env.JWT_SECRET, { expiresIn: '1h' });
}

async function run() {
    console.log('\n🧪 Running Clinic Dashboard — Favourite Doctors & Favourite Clinics Backend Tests\n');

    const users = new Map([
        ['usr-clinic-a', { id: 'usr-clinic-a', name: 'Apex Care', email: 'apex@test.in', phone: '9000011111', role: 'Clinic', status: 'ACTIVE', device_token: '{}' }],
        ['usr-clinic-b', { id: 'usr-clinic-b', name: 'Lotus Clinic', email: 'lotus@test.in', phone: '9000022222', role: 'Clinic', status: 'ACTIVE', device_token: '{}' }],
        ['usr-clinic-c', { id: 'usr-clinic-c', name: 'Zenith Hospital', email: 'zenith@test.in', phone: '9000033333', role: 'Clinic', status: 'ACTIVE', device_token: '{}' }],
        ['usr-doc-1', { id: 'usr-doc-1', name: 'Dr. Priya Rao', email: 'priya@test.in', phone: '9888800001', role: 'DOCTOR', status: 'ACTIVE', device_token: JSON.stringify({ personalPhone: '9888800001', clinicPhone: '9111100001' }) }],
        ['usr-doc-2', { id: 'usr-doc-2', name: 'Dr. Vikram Sen', email: 'vikram@test.in', phone: '9888800002', role: 'DOCTOR', status: 'ACTIVE', device_token: JSON.stringify({ personalPhone: '9888800002', clinicPhone: '9111100002' }) }],
        ['usr-pat-1', { id: 'usr-pat-1', name: 'Anu Patient', email: 'anu@test.in', phone: '9777700001', role: 'Patient', status: 'ACTIVE', device_token: '{}' }],
    ]);

    const clinicsList = [
        { id: 'cln-a', user_id: 'usr-clinic-a', clinic_name: 'Apex Care', city: 'Hyderabad', status: 'ACTIVE', verification_status: 'APPROVED', is_approved: true },
        { id: 'cln-b', user_id: 'usr-clinic-b', clinic_name: 'Lotus Clinic', city: 'Bengaluru', status: 'ACTIVE', verification_status: 'APPROVED', is_approved: true },
        { id: 'cln-c', user_id: 'usr-clinic-c', clinic_name: 'Zenith Hospital', city: 'Mumbai', status: 'ACTIVE', verification_status: 'APPROVED', is_approved: true },
        { id: 'cln-del', user_id: 'usr-clinic-del', clinic_name: 'Closed Clinic', city: 'Pune', status: 'DELETED', verification_status: 'APPROVED', is_deleted: true },
    ];

    const dentistsList = [
        {
            id: 'dent-1',
            user_id: 'usr-doc-1',
            name: 'Dr. Priya Rao',
            speciality: 'Cardiology',
            qualifications: 'MBBS, MD',
            experience_years: 9,
            clinic_id: 'cln-b',
            clinic_name: 'Lotus Clinic',
            city: 'Bengaluru',
            clinic_phone: '9111100001',
            personal_phone: '9888800001',
            availability_status: 'Available',
            verification_status: 'APPROVED',
            is_approved: true,
            status: 'ACTIVE',
            users: users.get('usr-doc-1'),
        },
        {
            id: 'dent-2',
            user_id: 'usr-doc-2',
            name: 'Dr. Vikram Sen',
            speciality: 'Orthodontics',
            qualifications: 'BDS, MDS',
            experience_years: 6,
            clinic_id: 'cln-c',
            clinic_name: 'Zenith Hospital',
            city: 'Mumbai',
            clinic_phone: '9111100002',
            personal_phone: '9888800002',
            availability_status: 'Available',
            verification_status: 'APPROVED',
            is_approved: true,
            status: 'ACTIVE',
            users: users.get('usr-doc-2'),
        },
    ];

    const orig = {
        from: supabaseAdmin.from,
        userFind: Schemas.User.find,
        userFindById: Schemas.User.findById,
        clinicFind: Schemas.Clinic.find,
        clinicFindOne: Schemas.Clinic.findOne,
        clinicFindById: Schemas.Clinic.findById,
        dentistFind: Schemas.Dentist.find,
        dentistFindById: Schemas.Dentist.findById,
        dentistFindOne: Schemas.Dentist.findOne,
    };

    try {
        Schemas.User.find = async () => Array.from(users.values());
        Schemas.User.findById = async (id) => users.get(String(id || '').trim()) || null;
        Schemas.Clinic.find = async () => [...clinicsList];
        Schemas.Clinic.findOne = async (q = {}) => {
            if (q.user_id) return clinicsList.find(c => c.user_id === q.user_id) || null;
            if (q.id) return clinicsList.find(c => c.id === q.id) || null;
            return null;
        };
        Schemas.Clinic.findById = async (id) => clinicsList.find(c => c.id === id) || null;
        Schemas.Dentist.find = async () => [...dentistsList];
        Schemas.Dentist.findById = async (id) => dentistsList.find(d => d.id === id) || null;
        Schemas.Dentist.findOne = async (q = {}) => {
            if (q.user_id) return dentistsList.find(d => d.user_id === q.user_id) || null;
            if (q.id) return dentistsList.find(d => d.id === q.id) || null;
            return null;
        };

        // Simulate real Supabase `users.device_token` persistence (optional tables absent -> 42P01)
        supabaseAdmin.from = (table) => {
            if (table === 'clinic_favourite_doctors' || table === 'clinic_favourite_clinics') {
                const err = { code: '42P01', message: `relation "public.${table}" does not exist` };
                const failChain = {
                    select: () => failChain,
                    insert: () => failChain,
                    delete: () => failChain,
                    eq: () => failChain,
                    order: () => Promise.resolve({ data: null, error: err }),
                    limit: () => Promise.resolve({ data: null, error: err }),
                    single: () => Promise.resolve({ data: null, error: err }),
                    then: (resolve) => resolve({ data: null, error: err }),
                };
                return failChain;
            }
            if (table === 'users') {
                let op = 'select';
                let patch = null;
                let filterId = null;
                const chain = {
                    select() { op = 'select'; return chain; },
                    update(p) { op = 'update'; patch = p; return chain; },
                    eq(col, val) {
                        if (col === 'id') filterId = String(val || '').trim();
                        if (op === 'update') {
                            const row = users.get(filterId);
                            if (row && patch) Object.assign(row, patch);
                            return Promise.resolve({ data: row || null, error: row ? null : { message: 'not found' } });
                        }
                        return chain;
                    },
                    maybeSingle() {
                        const row = users.get(filterId) || null;
                        return Promise.resolve({ data: row ? { ...row } : null, error: null });
                    },
                };
                return chain;
            }
            return orig.from.call(supabaseAdmin, table);
        };

        const tokenClinicA = signToken(users.get('usr-clinic-a'));
        const tokenClinicB = signToken(users.get('usr-clinic-b'));
        const tokenDoctor = signToken(users.get('usr-doc-1'));
        const tokenPatient = signToken(users.get('usr-pat-1'));

        let passed = 0;

        // 1. Clinic A starts empty
        {
            const dRes = await runHandler(clinicController.getClinicFavouriteDoctors, {
                headers: { authorization: `Bearer ${tokenClinicA}` }, query: {},
            });
            assert.strictEqual(dRes.statusCode, 200);
            assert.strictEqual(dRes.body.count, 0);
            assert.deepStrictEqual(dRes.body.doctorIds, []);

            const cRes = await runHandler(clinicController.getClinicFavouriteClinics, {
                headers: { authorization: `Bearer ${tokenClinicA}` }, query: {},
            });
            assert.strictEqual(cRes.statusCode, 200);
            assert.strictEqual(cRes.body.count, 0);
            assert.deepStrictEqual(cRes.body.clinicIds, []);
            console.log('  ✅ 1. Clinic A starts with empty Favourite Doctors & Favourite Clinics');
            passed++;
        }

        // 2. Clinic A adds Doctor 1 (deduplicated, personal phone hidden, persisted to users.device_token)
        {
            const add1 = await runHandler(clinicController.addClinicFavouriteDoctor, {
                headers: { authorization: `Bearer ${tokenClinicA}` },
                body: { targetDoctorId: 'dent-1' },
                query: {},
            });
            assert.strictEqual(add1.statusCode, 200);
            assert.strictEqual(add1.body.success, true);
            assert.deepStrictEqual(add1.body.doctorIds, ['dent-1']);
            assert.strictEqual(add1.body.doctors.length, 1);
            assert.strictEqual(add1.body.doctors[0].personalPhone, undefined);

            const addDup = await runHandler(clinicController.addClinicFavouriteDoctor, {
                headers: { authorization: `Bearer ${tokenClinicA}` },
                body: { targetDoctorId: 'dent-1' },
                query: {},
            });
            assert.strictEqual(addDup.statusCode, 200);
            assert.deepStrictEqual(addDup.body.doctorIds, ['dent-1'], 'Duplicate doctor favourite must be prevented');
            const persistedMeta = JSON.parse(users.get('usr-clinic-a').device_token);
            assert.deepStrictEqual(persistedMeta.clinicFavouriteDoctorIds, ['dent-1']);
            console.log('  ✅ 2. Clinic A adds Doctor 1 with deduplication, privacy, and permanent DB persistence');
            passed++;
        }

        // 3. Clinic A adds Partner Clinic B (deduplicated) and is blocked from adding own clinic or deleted clinic
        {
            const selfAdd = await runHandler(clinicController.addClinicFavouriteClinic, {
                headers: { authorization: `Bearer ${tokenClinicA}` },
                body: { clinicId: 'cln-a' },
                query: {},
            });
            assert.strictEqual(selfAdd.statusCode, 400);
            assert.strictEqual(selfAdd.body.code, 'CANNOT_FAVOURITE_OWN_CLINIC');

            const delAdd = await runHandler(clinicController.addClinicFavouriteClinic, {
                headers: { authorization: `Bearer ${tokenClinicA}` },
                body: { clinicId: 'cln-del' },
                query: {},
            });
            assert.strictEqual(delAdd.statusCode, 400);
            assert.strictEqual(delAdd.body.code, 'CLINIC_ACCOUNT_DELETED');

            const addClinic = await runHandler(clinicController.addClinicFavouriteClinic, {
                headers: { authorization: `Bearer ${tokenClinicA}` },
                body: { clinicId: 'cln-b' },
                query: {},
            });
            assert.strictEqual(addClinic.statusCode, 200);
            assert.deepStrictEqual(addClinic.body.clinicIds, ['cln-b']);

            const addClinicDup = await runHandler(clinicController.addClinicFavouriteClinic, {
                headers: { authorization: `Bearer ${tokenClinicA}` },
                body: { clinicId: 'cln-b' },
                query: {},
            });
            assert.strictEqual(addClinicDup.statusCode, 200);
            assert.deepStrictEqual(addClinicDup.body.clinicIds, ['cln-b'], 'Duplicate clinic favourite must be prevented');
            console.log('  ✅ 3. Clinic A adds Partner Clinic B (deduplicated), own clinic & deleted clinic rejected');
            passed++;
        }

        // 4. Strict multi-clinic isolation: Clinic B has independent favourites & cannot read Clinic A's
        {
            const bDocs = await runHandler(clinicController.getClinicFavouriteDoctors, {
                headers: { authorization: `Bearer ${tokenClinicB}` }, query: {},
            });
            assert.strictEqual(bDocs.statusCode, 200);
            assert.deepStrictEqual(bDocs.body.doctorIds, []);

            const bSpoof = await runHandler(clinicController.getClinicFavouriteDoctors, {
                headers: { authorization: `Bearer ${tokenClinicB}` },
                query: { ownerClinicId: 'usr-clinic-a' },
            });
            assert.strictEqual(bSpoof.statusCode, 403);

            const bAddDoc2 = await runHandler(clinicController.addClinicFavouriteDoctor, {
                headers: { authorization: `Bearer ${tokenClinicB}` },
                body: { targetDoctorId: 'dent-2' },
                query: {},
            });
            assert.strictEqual(bAddDoc2.statusCode, 200);
            assert.deepStrictEqual(bAddDoc2.body.doctorIds, ['dent-2']);

            const bAddClinicC = await runHandler(clinicController.addClinicFavouriteClinic, {
                headers: { authorization: `Bearer ${tokenClinicB}` },
                body: { clinicId: 'cln-c' },
                query: {},
            });
            assert.strictEqual(bAddClinicC.statusCode, 200);
            assert.deepStrictEqual(bAddClinicC.body.clinicIds, ['cln-c']);
            console.log('  ✅ 4. Clinic A & Clinic B maintain strictly isolated favourites (cross-clinic query blocked 403)');
            passed++;
        }

        // 5. Persistence across refresh / logout & login (re-fetch Clinic A)
        {
            const aDocsReload = await runHandler(clinicController.getClinicFavouriteDoctors, {
                headers: { authorization: `Bearer ${tokenClinicA}` }, query: {},
            });
            assert.strictEqual(aDocsReload.statusCode, 200);
            assert.deepStrictEqual(aDocsReload.body.doctorIds, ['dent-1']);

            const aClinicsReload = await runHandler(clinicController.getClinicFavouriteClinics, {
                headers: { authorization: `Bearer ${tokenClinicA}` }, query: {},
            });
            assert.strictEqual(aClinicsReload.statusCode, 200);
            assert.deepStrictEqual(aClinicsReload.body.clinicIds, ['cln-b']);
            console.log('  ✅ 5. Clinic A favourites persist cleanly across fresh re-fetch / re-login');
            passed++;
        }

        // 6. Removing favourites deletes association ONLY (doctor & clinic records + Clinic B unaffected)
        {
            const remDoc = await runHandler(clinicController.removeClinicFavouriteDoctor, {
                headers: { authorization: `Bearer ${tokenClinicA}` },
                params: { doctorId: 'dent-1' },
                query: {},
                body: {},
            });
            assert.strictEqual(remDoc.statusCode, 200);
            assert.deepStrictEqual(remDoc.body.doctorIds, []);
            assert.ok(dentistsList.some(d => d.id === 'dent-1'), 'Doctor account must remain intact');

            const remClinic = await runHandler(clinicController.removeClinicFavouriteClinic, {
                headers: { authorization: `Bearer ${tokenClinicA}` },
                params: { clinicId: 'cln-b' },
                query: {},
                body: {},
            });
            assert.strictEqual(remClinic.statusCode, 200);
            assert.deepStrictEqual(remClinic.body.clinicIds, []);
            assert.ok(clinicsList.some(c => c.id === 'cln-b'), 'Clinic account must remain intact');

            // Clinic B unaffected
            const bDocsStill = await runHandler(clinicController.getClinicFavouriteDoctors, {
                headers: { authorization: `Bearer ${tokenClinicB}` }, query: {},
            });
            assert.deepStrictEqual(bDocsStill.body.doctorIds, ['dent-2']);
            const bClinicsStill = await runHandler(clinicController.getClinicFavouriteClinics, {
                headers: { authorization: `Bearer ${tokenClinicB}` }, query: {},
            });
            assert.deepStrictEqual(bClinicsStill.body.clinicIds, ['cln-c']);
            console.log('  ✅ 6. Removing favourites updates only Clinic A and preserves records & Clinic B');
            passed++;
        }

        // 7. Role & auth enforcement: unauthenticated (401), Patient/Doctor (403)
        {
            const unauth = await runHandler(clinicController.getClinicFavouriteDoctors, { headers: {}, query: {} });
            assert.strictEqual(unauth.statusCode, 401);

            const patTry = await runHandler(clinicController.getClinicFavouriteDoctors, {
                headers: { authorization: `Bearer ${tokenPatient}` }, query: {},
            });
            assert.strictEqual(patTry.statusCode, 403);

            const docTry = await runHandler(clinicController.getClinicFavouriteClinics, {
                headers: { authorization: `Bearer ${tokenDoctor}` }, query: {},
            });
            assert.strictEqual(docTry.statusCode, 403);
            console.log('  ✅ 7. Unauthenticated (401) and non-clinic roles Patient/Doctor (403) strictly blocked');
            passed++;
        }

        console.log(`\n📊 Results: ${passed} passed, 0 failed\n`);
    } finally {
        supabaseAdmin.from = orig.from;
        Schemas.User.find = orig.userFind;
        Schemas.User.findById = orig.userFindById;
        Schemas.Clinic.find = orig.clinicFind;
        Schemas.Clinic.findOne = orig.clinicFindOne;
        Schemas.Clinic.findById = orig.clinicFindById;
        Schemas.Dentist.find = orig.dentistFind;
        Schemas.Dentist.findById = orig.dentistFindById;
        Schemas.Dentist.findOne = orig.dentistFindOne;
    }
}

run().catch((err) => {
    console.error('❌ Test failed:', err);
    process.exit(1);
});
