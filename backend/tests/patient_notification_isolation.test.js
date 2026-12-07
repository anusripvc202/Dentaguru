/**
 * Backend Tests: Patient Notification Isolation & "Admin Review Completed" Guard
 *
 * Verifies:
 * 1. Unregistered / unauthenticated caller receives 0 patient notifications (even if legacy 'ALL' row exists).
 * 2. Newly registered patient without symptoms receives 0 "Admin Review Completed" notifications.
 * 3. Missing/unregistered patient_id in markAdminReviewed NEVER creates a wildcard 'ALL' notification.
 * 4. Valid Admin review creates "Admin Review Completed" strictly for that patient's ID.
 * 5. Another patient never sees the reviewed patient's notification.
 * 6. Existing legitimate patient-scoped notifications continue to be returned cleanly.
 *
 * Run: node tests/patient_notification_isolation.test.js
 */

process.env.NODE_ENV = 'test';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const appointmentController = require('../src/controllers/appointmentController');
const problemRequestController = require('../src/controllers/problemRequestController');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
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

    console.log('\n🧪 Running Patient Notification Isolation Backend Tests...\n');

    await test('1. Unregistered / unauthenticated GET /notifications?role=Patient returns empty list (never leaks ALL or other patients)', async () => {
        const origFindForUser = Schemas.Notification.findForUser;
        let findForUserCalled = false;
        Schemas.Notification.findForUser = async () => {
            findForUserCalled = true;
            return [{ id: 'leaked', title: '📋 Admin Review Completed', recipient_id: 'ALL' }];
        };
        try {
            const req = { query: { role: 'Patient' }, user: null };
            const res = createMockRes();
            await appointmentController.getNotifications(req, res);

            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.deepStrictEqual(res.body.notifications, []);
            assert.strictEqual(res.body.count, 0);
            assert.strictEqual(findForUserCalled, false, 'findForUser must not be called for unregistered patient');
        } finally {
            Schemas.Notification.findForUser = origFindForUser;
        }
    });

    await test('2. Notification.create rejects Patient notifications with missing or wildcard ALL recipient_id', async () => {
        const r1 = await Schemas.Notification.create({
            recipient_role: 'Patient',
            recipient_id: 'ALL',
            title: '📋 Admin Review Completed',
            message: 'Should never broadcast',
            type: 'admin_reviewed',
        });
        assert.strictEqual(r1, null);

        const r2 = await Schemas.Notification.create({
            recipient_role: 'Patient',
            recipient_id: '',
            title: '📋 Admin Review Completed',
            message: 'Should never create without patient ID',
            type: 'admin_reviewed',
        });
        assert.strictEqual(r2, null);
    });

    await test('3. markAdminReviewed creates Admin Review Completed ONLY for a valid registered patient whose status became ADMIN_REVIEWED', async () => {
        const origReqFindById = Schemas.PatientProblemRequest.findById;
        const origReqUpdate = Schemas.PatientProblemRequest.findByIdAndUpdate;
        const origUserFindById = Schemas.User.findById;
        const origNotifCreate = Schemas.Notification.create;

        const createdNotifs = [];
        Schemas.Notification.create = async (payload) => {
            createdNotifs.push(payload);
            return { id: `notif-${createdNotifs.length}`, ...payload };
        };

        try {
            // Case A: Problem request with missing patient_id -> must NOT create 'ALL' notification
            Schemas.PatientProblemRequest.findById = async () => ({
                id: 'req-missing-patient',
                patient_id: '',
                status: 'PENDING_ADMIN_REVIEW',
            });
            Schemas.PatientProblemRequest.findByIdAndUpdate = async (id, patch) => ({
                id,
                patient_id: '',
                ...patch,
            });
            Schemas.User.findById = async () => null;

            const resA = createMockRes();
            await problemRequestController.markAdminReviewed(
                { params: { id: 'req-missing-patient' }, body: { notes: 'checked' }, user: { id: 'admin-1', role: 'Admin' } },
                resA
            );
            assert.strictEqual(resA.statusCode, 200);
            assert.strictEqual(createdNotifs.length, 0, 'Must not create notification when patient_id is missing');

            // Case B: Problem request belonging to valid registered patient -> creates notification strictly for pat-valid-1
            Schemas.PatientProblemRequest.findById = async () => ({
                id: 'req-valid-1',
                patient_id: 'pat-valid-1',
                status: 'PENDING_ADMIN_REVIEW',
            });
            Schemas.PatientProblemRequest.findByIdAndUpdate = async (id, patch) => ({
                id,
                patient_id: 'pat-valid-1',
                ...patch,
            });
            Schemas.User.findById = async (id) => (id === 'pat-valid-1' ? { id: 'pat-valid-1', role: 'Patient', name: 'Ananya' } : null);

            const resB = createMockRes();
            await problemRequestController.markAdminReviewed(
                { params: { id: 'req-valid-1' }, body: { notes: 'Reviewed cleanly' }, user: { id: 'admin-1', role: 'Admin' } },
                resB
            );
            assert.strictEqual(resB.statusCode, 200);
            assert.strictEqual(createdNotifs.length, 1);
            assert.strictEqual(createdNotifs[0].recipient_role, 'Patient');
            assert.strictEqual(createdNotifs[0].recipient_id, 'pat-valid-1');
            assert.strictEqual(createdNotifs[0].title, '📋 Admin Review Completed');
            assert.strictEqual(createdNotifs[0].type, 'admin_reviewed');
        } finally {
            Schemas.PatientProblemRequest.findById = origReqFindById;
            Schemas.PatientProblemRequest.findByIdAndUpdate = origReqUpdate;
            Schemas.User.findById = origUserFindById;
            Schemas.Notification.create = origNotifCreate;
        }
    });

    await test('4. Notification.findForUser blocks legacy recipient_id=ALL row for new/unregistered patients and strictly isolates Patient A vs Patient B', async () => {
        const supabaseMod = require('../src/config/supabase');
        const origFrom = supabaseMod.supabaseAdmin.from;

        const fakeRows = [
            {
                id: 'e30c2ae9-7948-4447-a6b5-15a57b8db0cd',
                recipient_role: 'Patient',
                recipient_id: 'ALL',
                title: '📋 Admin Review Completed',
                message: 'Admin has reviewed your symptoms. A specialized doctor will be assigned shortly.',
                type: 'admin_reviewed',
                read: false,
                created_at: '2026-12-02T08:32:56.750526+00:00',
            },
            {
                id: 'notif-pat-a-1',
                recipient_role: 'Patient',
                recipient_id: 'pat-a-uuid',
                title: '📋 Admin Review Completed',
                message: 'Admin has reviewed your symptoms. A specialized doctor will be assigned shortly.',
                type: 'admin_reviewed',
                read: false,
                created_at: '2026-12-07T10:00:00.000Z',
            },
            {
                id: 'notif-pat-b-1',
                recipient_role: 'Patient',
                recipient_id: 'pat-b-uuid',
                title: '🎉 Appointment Confirmed',
                message: 'Your appointment with Dr. Rao is confirmed.',
                type: 'appointment_confirmed',
                read: false,
                created_at: '2026-12-07T10:05:00.000Z',
            },
        ];

        supabaseMod.supabaseAdmin.from = (table) => {
            if (table === 'notifications') {
                return {
                    select: () => ({
                        order: () => ({
                            limit: async () => ({ data: fakeRows, error: null }),
                        }),
                    }),
                };
            }
            return {
                select: () => ({
                    eq: () => ({
                        maybeSingle: async () => ({ data: null, error: null }),
                        single: async () => ({ data: null, error: null }),
                        limit: async () => ({ data: [], error: null }),
                    }),
                }),
            };
        };

        try {
            // Unregistered user -> 0 rows
            const unreg = await Schemas.Notification.findForUser({ role: 'Patient', userId: '' });
            assert.deepStrictEqual(unreg, []);

            // Newly registered Patient C (no symptoms submitted) -> 0 rows (legacy 'ALL' row blocked!)
            const patC = await Schemas.Notification.findForUser({ role: 'Patient', userId: 'pat-c-new' });
            assert.deepStrictEqual(patC, []);

            // Patient A -> sees ONLY their own Admin Review Completed notification (NOT 'ALL', NOT Patient B)
            const patA = await Schemas.Notification.findForUser({ role: 'Patient', userId: 'pat-a-uuid' });
            assert.strictEqual(patA.length, 1);
            assert.strictEqual(patA[0].id, 'notif-pat-a-1');

            // Patient B -> sees ONLY their own Appointment Confirmed notification (NOT Patient A's Admin Review Completed)
            const patB = await Schemas.Notification.findForUser({ role: 'Patient', userId: 'pat-b-uuid' });
            assert.strictEqual(patB.length, 1);
            assert.strictEqual(patB[0].id, 'notif-pat-b-1');
        } finally {
            supabaseMod.supabaseAdmin.from = origFrom;
        }
    });

    console.log(`\nResults: ${passed} passed, ${failed} failed\n`);
    process.exit(failed > 0 ? 1 : 0);
}

runTests();
