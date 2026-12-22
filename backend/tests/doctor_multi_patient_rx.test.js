const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://example.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-multi-rx';
process.env.REFRESH_SECRET = process.env.REFRESH_SECRET || 'test-refresh-secret-multi-rx';

function makeRes() {
    const res = {
        statusCode: 200,
        body: null,
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
    return res;
}

function loadRecordControllerWithMocks({
    users,
    dentists,
    referrals,
    doctorPatientLinks,
    store,
}) {
    const schemasPath = require.resolve('../src/models/Schemas');
    const docAccessPath = require.resolve('../src/utils/doctorPatientAccessHelper');
    const clinicAccessPath = require.resolve('../src/utils/clinicPatientAccessHelper');
    const storagePath = require.resolve('../src/services/supabaseStorageService');
    const ctrlPath = require.resolve('../src/controllers/recordController');

    const savedCache = new Map();
    for (const p of [schemasPath, docAccessPath, clinicAccessPath, storagePath, ctrlPath]) {
        savedCache.set(p, require.cache[p]);
    }

    const MedicalRecord = {
        async create(data) {
            const row = {
                id: `rec-${store.length + 1}`,
                created_at: new Date().toISOString(),
                updated_at: new Date().toISOString(),
                ...data,
            };
            store.push(row);
            return row;
        },
        async find(query = {}) {
            return store.filter((r) => {
                if (query.patient_id && String(r.patient_id) !== String(query.patient_id)) return false;
                return true;
            });
        },
        async findById(id) {
            return store.find((r) => String(r.id) === String(id)) || null;
        },
    };

    const User = {
        async findById(id) {
            return users.get(String(id)) || null;
        },
        async find(query = {}) {
            return [...users.values()].filter((u) => {
                if (query.id && u.id !== query.id) return false;
                return true;
            });
        },
    };

    const Dentist = {
        async findById(id) {
            return [...dentists.values()].find((d) => d.id === id || d.user_id === id) || null;
        },
    };

    const Referral = {
        async findById(id) {
            return referrals.get(String(id)) || null;
        },
    };

    require.cache[schemasPath] = {
        id: schemasPath,
        filename: schemasPath,
        loaded: true,
        exports: {
            MedicalRecord,
            User,
            Dentist,
            Referral,
            Clinic: {},
            ClinicDoctor: {},
            Notification: { create: async (d) => d },
            Appointment: {},
            PatientProblemRequest: {},
            SubAdminDistrict: { canSubAdminAccessPatientSync: () => ({ allowed: false }) },
            ensureClinicManagersTable: async () => {},
            async resolveUserUuid(rawId) {
                return users.has(String(rawId)) ? String(rawId) : null;
            },
            async resolveDentistIds(rawId) {
                const match = [...dentists.values()].find((d) => d.id === rawId || d.user_id === rawId);
                return match
                    ? { dentistTableId: match.id, userId: match.user_id, userTableId: match.user_id }
                    : { dentistTableId: null, userId: null, userTableId: null };
            },
        },
    };

    require.cache[docAccessPath] = {
        id: docAccessPath,
        filename: docAccessPath,
        loaded: true,
        exports: {
            async isPatientAuthorizedForDoctor(doctorUserId, { patientId }) {
                const allowed = doctorPatientLinks.get(String(doctorUserId)) || new Set();
                return { authorized: allowed.has(String(patientId)) };
            },
        },
    };

    require.cache[clinicAccessPath] = {
        id: clinicAccessPath,
        filename: clinicAccessPath,
        loaded: true,
        exports: {
            isPatientAuthorizedForClinic: async () => ({ authorized: false }),
        },
    };

    require.cache[storagePath] = {
        id: storagePath,
        filename: storagePath,
        loaded: true,
        exports: {
            defaultBucket: 'medical-records',
            phiBucket: 'medical-records-phi',
        },
    };

    delete require.cache[ctrlPath];
    const ctrl = require(ctrlPath);

    return {
        ctrl,
        restore() {
            for (const [p, entry] of savedCache.entries()) {
                if (entry) require.cache[p] = entry;
                else delete require.cache[p];
            }
        },
    };
}

test('Doctor multi-patient E-Prescription creation, isolation, and anti-spoofing', async (t) => {
    const DOC_A_USER = 'doc-a-user';
    const DOC_A_ID = 'doc-a-dentist';
    const DOC_B_USER = 'doc-b-user';
    const DOC_B_ID = 'doc-b-dentist';
    const DOC_X_USER = 'doc-x-user';
    const DOC_X_ID = 'doc-x-dentist';

    const ANU = '11111111-1111-4111-8111-111111111111';
    const RAVI = '22222222-2222-4222-8222-222222222222';
    const PRIYA = '33333333-3333-4333-8333-333333333333';

    const users = new Map([
        [DOC_A_USER, { id: DOC_A_USER, name: 'Dr. Alpha', role: 'Dentist', email: 'a@gs.test' }],
        [DOC_B_USER, { id: DOC_B_USER, name: 'Dr. Beta', role: 'Dentist', email: 'b@gs.test' }],
        [DOC_X_USER, { id: DOC_X_USER, name: 'Dr. Unauth', role: 'Dentist', email: 'x@gs.test' }],
        [ANU, { id: ANU, name: 'Anu', role: 'Patient' }],
        [RAVI, { id: RAVI, name: 'Ravi', role: 'Patient' }],
        [PRIYA, { id: PRIYA, name: 'Priya', role: 'Patient' }],
    ]);

    const dentists = new Map([
        [DOC_A_ID, { id: DOC_A_ID, user_id: DOC_A_USER, name: 'Dr. Alpha', speciality: 'Neurology', qualifications: 'MBBS, MD' }],
        [DOC_B_ID, { id: DOC_B_ID, user_id: DOC_B_USER, name: 'Dr. Beta', speciality: 'Cardiology', qualifications: 'MBBS, DM' }],
        [DOC_X_ID, { id: DOC_X_ID, user_id: DOC_X_USER, name: 'Dr. Unauth', speciality: 'Dermatology', qualifications: 'MBBS' }],
    ]);

    const referrals = new Map([
        ['ref-owned-by-b', {
            id: 'ref-owned-by-b',
            referrer_patient_id: DOC_B_USER,
            doctor_id: DOC_B_ID,
            referred_patient_id: ANU,
        }],
    ]);

    const doctorPatientLinks = new Map([
        [DOC_A_USER, new Set([ANU, RAVI, PRIYA])],
        [DOC_B_USER, new Set([ANU])],
        [DOC_X_USER, new Set()],
    ]);

    const store = [];
    const { ctrl, restore } = loadRecordControllerWithMocks({
        users,
        dentists,
        referrals,
        doctorPatientLinks,
        store,
    });
    t.after(() => restore());

    const docAUser = { id: DOC_A_USER, role: 'Dentist', name: 'Dr. Alpha', email: 'a@gs.test' };
    const docBUser = { id: DOC_B_USER, role: 'Dentist', name: 'Dr. Beta', email: 'b@gs.test' };
    const docXUser = { id: DOC_X_USER, role: 'Dentist', name: 'Dr. Unauth', email: 'x@gs.test' };

    await t.test('1. Authorized Doctor A issues independent prescriptions to Anu, Ravi, and Priya', async () => {
        for (const [pid, pname, diag, med] of [
            [ANU, 'Anu', 'Migraine', 'Sumatriptan 50mg'],
            [RAVI, 'Ravi', 'Tension Headache', 'Paracetamol 500mg'],
            [PRIYA, 'Priya', 'Vertigo', 'Betahistine 16mg'],
        ]) {
            const res = makeRes();
            await ctrl.createRecord({
                user: docAUser,
                body: {
                    patientId: pid,
                    patientName: pname,
                    type: 'prescription',
                    recordSource: 'doctor_issued',
                    title: diag,
                    diagnosis: diag,
                    items: [{ name: med, dosage: '1 Tablet', frequency: '1-0-1', duration: '5 Days' }],
                    approvedByDoctor: true,
                },
            }, res);
            assert.equal(res.statusCode, 201, `Expected 201 for ${pname}, got ${res.statusCode}: ${JSON.stringify(res.body)}`);
            assert.equal(res.body.record.patientId, pid);
            assert.equal(res.body.record.patientName, pname);
            assert.equal(res.body.record.dentistId, DOC_A_ID);
            assert.equal(res.body.record.diagnosis, diag);
        }
        assert.equal(store.length, 3);
    });

    await t.test('2. Each patient only sees their own prescription', async () => {
        for (const [pid, expectedDiag] of [
            [ANU, 'Migraine'],
            [RAVI, 'Tension Headache'],
            [PRIYA, 'Vertigo'],
        ]) {
            const res = makeRes();
            await ctrl.getPatientRecords({
                user: { id: pid, role: 'Patient' },
                query: { patientId: pid },
            }, res);
            assert.equal(res.statusCode, 200);
            assert.equal(res.body.records.length, 1);
            assert.equal(res.body.records[0].patientId, pid);
            assert.equal(res.body.records[0].diagnosis, expectedDiag);
        }

        // Anu attempting to query Ravi's records gets 403
        const forbidden = makeRes();
        await ctrl.getPatientRecords({
            user: { id: ANU, role: 'Patient' },
            query: { patientId: RAVI },
        }, forbidden);
        assert.equal(forbidden.statusCode, 403);
    });

    await t.test('3. Unauthorized Doctor X gets 403 prescribing for Anu', async () => {
        const res = makeRes();
        await ctrl.createRecord({
            user: docXUser,
            body: {
                patientId: ANU,
                type: 'prescription',
                recordSource: 'doctor_issued',
                title: 'Unauthorized Rx',
                diagnosis: 'Unauthorized Rx',
                items: [{ name: 'TestMed' }],
            },
        }, res);
        assert.equal(res.statusCode, 403);
        assert.equal(store.length, 3);
    });

    await t.test('4. Doctor A cannot spoof Doctor B dentistId even via a bogus referralId', async () => {
        const res = makeRes();
        await ctrl.createRecord({
            user: docAUser,
            body: {
                patientId: ANU,
                dentistId: DOC_B_ID,
                referralId: 'ref-owned-by-b',
                type: 'prescription',
                recordSource: 'doctor_issued',
                title: 'Anti-Spoof Check',
                diagnosis: 'Anti-Spoof Check',
                items: [{ name: 'SafeMed' }],
            },
        }, res);
        assert.equal(res.statusCode, 201);
        assert.equal(res.body.record.dentistId, DOC_A_ID, 'Must force dentistId to authenticated Doctor A');
        assert.equal(res.body.record.referralId, '', 'Must strip unauthorized referralId');
    });

    await t.test('5. Non-existent or name-only patientId returns 404', async () => {
        const res = makeRes();
        await ctrl.createRecord({
            user: docAUser,
            body: {
                patientId: 'Anu',
                type: 'prescription',
                recordSource: 'doctor_issued',
                title: 'Name Only Test',
                items: [{ name: 'Med' }],
            },
        }, res);
        assert.equal(res.statusCode, 404);
    });

    await t.test('6. Doctor record listing isolates Doctor A vs Doctor B prescriptions', async () => {
        const docBCreate = makeRes();
        await ctrl.createRecord({
            user: docBUser,
            body: {
                patientId: ANU,
                type: 'prescription',
                recordSource: 'doctor_issued',
                title: 'Cardio Rx',
                diagnosis: 'Cardio Rx',
                items: [{ name: 'Aspirin 75mg' }],
            },
        }, docBCreate);
        assert.equal(docBCreate.statusCode, 201);

        const docAList = makeRes();
        await ctrl.getPatientRecords({ user: docAUser, query: {} }, docAList);
        assert.equal(docAList.statusCode, 200);
        assert.equal(docAList.body.records.length, 4);
        assert.ok(docAList.body.records.every((r) => r.dentistId === DOC_A_ID));

        const docBList = makeRes();
        await ctrl.getPatientRecords({ user: docBUser, query: {} }, docBList);
        assert.equal(docBList.statusCode, 200);
        assert.equal(docBList.body.records.length, 1);
        assert.equal(docBList.body.records[0].diagnosis, 'Cardio Rx');
    });

    await t.test('7. Edge Core synced recordController includes doctorAuthorizedViaReferral guard', () => {
        const edgePath = path.resolve(__dirname, '../../supabase/functions/_shared/core/controllers/recordController.js');
        const edgeSrc = fs.readFileSync(edgePath, 'utf8');
        assert.ok(edgeSrc.includes('doctorAuthorizedViaReferral'));
    });
});
