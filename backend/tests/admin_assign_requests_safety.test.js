const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const { supabaseAdmin } = require('../src/config/supabase');
const problemRequestController = require('../src/controllers/problemRequestController');
const { computeAdminDashboardMetrics } = require('../src/controllers/adminDashboardMetricsController');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        status(code) {
            this.statusCode = code;
            return this;
        },
        json(payload) {
            this.body = payload;
            return this;
        },
    };
}

async function run() {
    let passed = 0;
    const restoreAll = () => {
        Schemas.PatientProblemRequest.findById = orig.prFindById;
        Schemas.PatientProblemRequest.find = orig.prFind;
        Schemas.PatientProblemRequest.atomicAssignDoctor = orig.prAtomicAssign;
        Schemas.Dentist.findById = orig.dentistFindById;
        Schemas.Dentist.findOne = orig.dentistFindOne;
        Schemas.User.findById = orig.userFindById;
        Schemas.User.find = orig.userFind;
        Schemas.DentistSuggestion.create = orig.suggCreate;
        Schemas.DentistSuggestion.markPreviousReassigned = orig.suggMarkReassigned;
        Schemas.Notification.create = orig.notifCreate;
        Schemas.PatientAssignmentHistory.recordAssignment = orig.histRecord;
        Schemas.District.find = orig.districtFind;
        Schemas.District.resolvePatientDistrictStrict = orig.districtResolveStrict;
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = orig.subAdminGetDistricts;
        supabaseAdmin.from = orig.supabaseFrom;
        if (typeof Schemas.District._resetCacheForTest === 'function') {
            Schemas.District._resetCacheForTest();
        }
    };

    const test = async (name, fn) => {
        try {
            await fn();
            passed++;
            console.log(`  PASS: ${name}`);
        } catch (err) {
            console.error(`  FAIL: ${name}`);
            console.error(err);
            process.exitCode = 1;
        } finally {
            restoreAll();
        }
    };

    console.log('Running Admin Assign Requests Safety Backend Tests...');

    // Save original methods to restore cleanly after every test
    const orig = {
        prFindById: Schemas.PatientProblemRequest.findById,
        prFind: Schemas.PatientProblemRequest.find,
        prAtomicAssign: Schemas.PatientProblemRequest.atomicAssignDoctor,
        dentistFindById: Schemas.Dentist.findById,
        dentistFindOne: Schemas.Dentist.findOne,
        userFindById: Schemas.User.findById,
        userFind: Schemas.User.find,
        suggCreate: Schemas.DentistSuggestion.create,
        suggMarkReassigned: Schemas.DentistSuggestion.markPreviousReassigned,
        notifCreate: Schemas.Notification.create,
        histRecord: Schemas.PatientAssignmentHistory.recordAssignment,
        districtFind: Schemas.District.find,
        districtResolveStrict: Schemas.District.resolvePatientDistrictStrict,
        subAdminGetDistricts: Schemas.SubAdminDistrict.getDistrictsForSubAdmin,
        supabaseFrom: supabaseAdmin.from,
    };

    const adminUser = { id: 'admin-1', role: 'ADMIN', name: 'Main Admin' };

    try {
        await test('1. Blocks assignment/reassignment on COMPLETED, CLOSED, CANCELLED, and DENTIST_ACCEPTED requests (409)', async () => {
            for (const lockedStatus of ['COMPLETED', 'CLOSED', 'CANCELLED', 'DENTIST_ACCEPTED']) {
                Schemas.PatientProblemRequest.findById = async () => ({
                    id: 'req-1',
                    patient_id: 'pat-1',
                    status: lockedStatus,
                    suggested_dentist_id: 'doc-a',
                    updated_at: '2026-12-15T00:00:00Z',
                });

                const req = {
                    params: { id: 'req-1' },
                    body: { dentistId: 'doc-b' },
                    user: adminUser,
                };
                const res = createMockRes();
                await problemRequestController.suggestDentist(req, res);
                assert.strictEqual(res.statusCode, 409, `Expected 409 for status ${lockedStatus}`);
                assert.strictEqual(res.body.success, false);
                assert.strictEqual(res.body.code, 'REQUEST_STATUS_LOCKED');
            }
            restoreAll();
        });

        await test('2. Rejects deleted, inactive, and non-APPROVED doctors; warns & requires confirmation for unavailable doctor', async () => {
            Schemas.PatientProblemRequest.findById = async () => ({
                id: 'req-2',
                patient_id: 'pat-1',
                problem_category: 'Dental Pain',
                status: 'PENDING_ADMIN_REVIEW',
                suggested_dentist_id: null,
                updated_at: '2026-12-15T00:00:00Z',
            });
            Schemas.User.findById = async (id) => {
                if (id === 'pat-1') return { id: 'pat-1', name: 'Pat', city: 'Hyderabad', state: 'Telangana' };
                if (id === 'u-inactive') return { id: 'u-inactive', name: 'Dr Inactive', status: 'INACTIVE' };
                return { id, name: 'Dr Valid', status: 'ACTIVE' };
            };
            Schemas.Dentist.findOne = async () => null;

            // 2a. Deleted doctor
            Schemas.Dentist.findById = async () => ({
                id: 'doc-del',
                user_id: 'u-del',
                is_deleted: true,
                verification_status: 'APPROVED',
                is_available: true,
            });
            let res = createMockRes();
            await problemRequestController.suggestDentist({ params: { id: 'req-2' }, body: { dentistId: 'doc-del' }, user: adminUser }, res);
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body.code, 'DOCTOR_INACTIVE');

            // 2b. Inactive linked user
            Schemas.Dentist.findById = async () => ({
                id: 'doc-inact',
                user_id: 'u-inactive',
                verification_status: 'APPROVED',
                is_available: true,
            });
            res = createMockRes();
            await problemRequestController.suggestDentist({ params: { id: 'req-2' }, body: { dentistId: 'doc-inact' }, user: adminUser }, res);
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body.code, 'DOCTOR_INACTIVE');

            // 2c. Pending verification (non-APPROVED) doctor
            Schemas.Dentist.findById = async () => ({
                id: 'doc-pend',
                user_id: 'u-pend',
                verification_status: 'PENDING_VERIFICATION',
                is_available: true,
            });
            res = createMockRes();
            await problemRequestController.suggestDentist({ params: { id: 'req-2' }, body: { dentistId: 'doc-pend' }, user: adminUser }, res);
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body.code, 'DOCTOR_NOT_APPROVED');

            // 2d. Approved but unavailable doctor -> 409 requiresConfirmation first
            Schemas.Dentist.findById = async () => ({
                id: 'doc-off',
                user_id: 'u-off',
                name: 'Offline Doc',
                verification_status: 'APPROVED',
                is_available: false,
                availability_status: 'Unavailable',
            });
            res = createMockRes();
            await problemRequestController.suggestDentist({ params: { id: 'req-2' }, body: { dentistId: 'doc-off' }, user: adminUser }, res);
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body.code, 'DOCTOR_UNAVAILABLE');
            assert.strictEqual(res.body.requiresConfirmation, true);

            // 2e. Confirm unavailable -> succeeds with availabilityWarning
            Schemas.PatientProblemRequest.atomicAssignDoctor = async (id, { updateData }) => ({ id, ...updateData });
            Schemas.DentistSuggestion.create = async (p) => p;
            Schemas.Notification.create = async (p) => p;
            Schemas.PatientAssignmentHistory.recordAssignment = async (p) => p;
            res = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-2' }, body: { dentistId: 'doc-off', confirmUnavailable: true }, user: adminUser },
                res
            );
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert(res.body.availabilityWarning, 'Expected availabilityWarning when assigning unavailable doctor');

            restoreAll();
        });

        await test('3. Reassignment Doctor A -> Doctor B marks previous suggestion REASSIGNED, notifies both doctors, and removes from Doctor A queue', async () => {
            const dbRow = {
                id: 'req-3',
                patient_id: 'pat-1',
                problem_category: 'Root Canal',
                status: 'DENTIST_ASSIGNED',
                suggested_dentist_id: 'doc-a',
                updated_at: '2026-12-15T01:00:00Z',
            };
            let markedReassignedReqId = null;
            const createdNotifications = [];
            const recordedAudit = [];
            const createdSuggestions = [];

            Schemas.PatientProblemRequest.findById = async () => ({ ...dbRow });
            Schemas.Dentist.findById = async (id) => {
                if (id === 'doc-a') return { id: 'doc-a', user_id: 'user-doc-a', name: 'Dr. Alpha', verification_status: 'APPROVED', is_available: true };
                if (id === 'doc-b') return { id: 'doc-b', user_id: 'user-doc-b', name: 'Dr. Beta', verification_status: 'APPROVED', is_available: true };
                return null;
            };
            Schemas.Dentist.findOne = async ({ $or }) => {
                const flat = ($or || []).flatMap((o) => Object.values(o));
                if (flat.includes('doc-a') || flat.includes('user-doc-a')) return { id: 'doc-a', user_id: 'user-doc-a' };
                if (flat.includes('doc-b') || flat.includes('user-doc-b')) return { id: 'doc-b', user_id: 'user-doc-b' };
                return null;
            };
            Schemas.User.findById = async (id) => ({ id, name: id === 'pat-1' ? 'Patient One' : 'Doctor', status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana' });
            Schemas.User.find = async () => [{ id: 'pat-1', role: 'Patient', name: 'Patient One', phone: '9999999999' }];
            Schemas.PatientProblemRequest.atomicAssignDoctor = async (id, { expectedDentistId, updateData }) => {
                if (dbRow.suggested_dentist_id !== expectedDentistId) return null;
                Object.assign(dbRow, updateData);
                return { ...dbRow };
            };
            Schemas.DentistSuggestion.markPreviousReassigned = async (reqId) => {
                markedReassignedReqId = reqId;
                return [{ request_id: reqId, status: 'REASSIGNED' }];
            };
            Schemas.DentistSuggestion.create = async (s) => {
                createdSuggestions.push(s);
                return s;
            };
            Schemas.PatientAssignmentHistory.recordAssignment = async (a) => {
                recordedAudit.push(a);
                return a;
            };
            Schemas.Notification.create = async (n) => {
                createdNotifications.push(n);
                return n;
            };

            const res = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-3' }, body: { dentistId: 'doc-b', notes: 'Switching specialist' }, user: adminUser },
                res
            );

            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.strictEqual(res.body.reassigned, true);
            assert.strictEqual(markedReassignedReqId, 'req-3');
            assert.strictEqual(recordedAudit[0].status, 'REASSIGNED');
            assert.strictEqual(createdSuggestions[0].dentist_id, 'doc-b');
            assert.strictEqual(createdSuggestions[0].status, 'SUGGESTED');

            // Verify notifications: Patient + Doctor A (reassigned) + Doctor B (new assignment)
            assert(createdNotifications.some((n) => n.recipient_role === 'Dentist' && n.recipient_id === 'user-doc-a' && n.type === 'referral_reassigned'), 'Previous doctor A must be notified');
            assert(createdNotifications.some((n) => n.recipient_role === 'Dentist' && n.recipient_id === 'user-doc-b' && n.type === 'referral_received'), 'New doctor B must be notified');
            assert(createdNotifications.some((n) => n.recipient_role === 'Patient' && n.recipient_id === 'pat-1'), 'Patient must be notified');

            // Verify Doctor A no longer sees req-3 while Doctor B DOES see req-3
            Schemas.PatientProblemRequest.find = async () => [{ ...dbRow }];
            Schemas.User.findOne = async ({ $or }) => {
                const vals = ($or || []).flatMap((o) => Object.values(o));
                if (vals.includes('user-doc-a')) return { id: 'user-doc-a', role: 'Doctor' };
                if (vals.includes('user-doc-b')) return { id: 'user-doc-b', role: 'Doctor' };
                return null;
            };

            const resDocA = createMockRes();
            await problemRequestController.getDentistAssignedRequests({ user: { id: 'user-doc-a', role: 'Doctor' }, query: {} }, resDocA);
            assert.strictEqual(resDocA.statusCode, 200);
            assert.strictEqual(resDocA.body.requests.length, 0, 'Doctor A must no longer see reassigned request');

            const resDocB = createMockRes();
            await problemRequestController.getDentistAssignedRequests({ user: { id: 'user-doc-b', role: 'Doctor' }, query: {} }, resDocB);
            assert.strictEqual(resDocB.statusCode, 200);
            assert.strictEqual(resDocB.body.requests.length, 1, 'Doctor B must see the active reassigned request');
            assert.strictEqual(resDocB.body.requests[0].id, 'req-3');

            restoreAll();
        });

        await test('4. Concurrent assignment by two Admins: atomic update lets exactly one succeed and rejects second with 409', async () => {
            const dbRow = {
                id: 'req-4',
                patient_id: 'pat-1',
                problem_category: 'Orthodontics',
                status: 'PENDING_ADMIN_REVIEW',
                suggested_dentist_id: null,
                updated_at: '2026-12-15T02:00:00Z',
            };
            let suggestionInserts = 0;
            let notifInserts = 0;

            Schemas.PatientProblemRequest.findById = async () => ({ ...dbRow });
            Schemas.Dentist.findById = async (id) => ({
                id,
                user_id: `u-${id}`,
                name: `Dr. ${id}`,
                verification_status: 'APPROVED',
                is_available: true,
            });
            Schemas.User.findById = async (id) => ({ id, name: 'User', status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana' });
            Schemas.PatientProblemRequest.atomicAssignDoctor = async (id, { expectedStatus, expectedDentistId, expectedUpdatedAt, updateData }) => {
                // Simulates PostgreSQL row-level atomic UPDATE ... WHERE
                if (
                    dbRow.status !== expectedStatus ||
                    dbRow.suggested_dentist_id !== expectedDentistId ||
                    dbRow.updated_at !== expectedUpdatedAt
                ) {
                    return null;
                }
                Object.assign(dbRow, updateData);
                return { ...dbRow };
            };
            Schemas.DentistSuggestion.create = async (s) => {
                suggestionInserts++;
                return s;
            };
            Schemas.Notification.create = async (n) => {
                notifInserts++;
                return n;
            };
            Schemas.PatientAssignmentHistory.recordAssignment = async (a) => a;

            const res1 = createMockRes();
            const res2 = createMockRes();
            await Promise.all([
                problemRequestController.suggestDentist({ params: { id: 'req-4' }, body: { dentistId: 'doc-1' }, user: adminUser }, res1),
                problemRequestController.suggestDentist({ params: { id: 'req-4' }, body: { dentistId: 'doc-2' }, user: { id: 'admin-2', role: 'ADMIN', name: 'Admin 2' } }, res2),
            ]);

            const statuses = [res1.statusCode, res2.statusCode].sort();
            assert.deepStrictEqual(statuses, [200, 409], `Expected [200, 409] for concurrent assigns, got ${JSON.stringify(statuses)}`);
            const loser = res1.statusCode === 409 ? res1 : res2;
            assert.strictEqual(loser.body.code, 'CONCURRENT_ASSIGNMENT_CONFLICT');
            assert.strictEqual(suggestionInserts, 1, 'Only winning admin may create dentist_suggestions row');
            assert.strictEqual(notifInserts, 2, 'Only winning admin may notify patient + 1 doctor');

            restoreAll();
        });

        await test('5. Admin pending metrics count includes unassigned coordinator escalation requests (ASSIGNED, CONTACTING_PATIENT)', () => {
            const metrics = computeAdminDashboardMetrics({
                problemRequests: [
                    { id: 'r1', status: 'PENDING_ADMIN_REVIEW', suggested_dentist_id: null },
                    { id: 'r2', status: 'ADMIN_REVIEWED', suggested_dentist_id: null },
                    { id: 'r3', status: 'ASSIGNED', suggested_dentist_id: null },
                    { id: 'r4', status: 'CONTACTING_PATIENT', suggested_dentist_id: '' },
                    { id: 'r5', status: 'DENTIST_ASSIGNED', suggested_dentist_id: 'doc-1' },
                    { id: 'r6', status: 'DENTIST_ACCEPTED', suggested_dentist_id: 'doc-1' },
                ],
            });
            assert.strictEqual(metrics.requestsAwaitingDoctor, 4);
        });

        await test('6. Bug 1 regression: Joined users missing status triggers User.findById; inactive/deleted/missing-status users are rejected (409) and never default to ACTIVE', async () => {
            Schemas.PatientProblemRequest.findById = async () => ({
                id: 'req-bug1',
                patient_id: 'pat-1',
                problem_category: 'General Checkup',
                status: 'PENDING_ADMIN_REVIEW',
                suggested_dentist_id: null,
                updated_at: '2026-12-15T03:00:00Z',
            });
            Schemas.Dentist.findOne = async () => null;
            Schemas.District.find = async () => [];

            // 6a. Joined users object present without status + fallback User.findById reveals INACTIVE -> 409 DOCTOR_INACTIVE
            Schemas.Dentist.findById = async () => ({
                id: 'doc-bug1-a',
                user_id: 'u-bug1-inact',
                verification_status: 'APPROVED',
                is_available: true,
                users: { name: 'Dr Partial Join', email: 'partial@example.com' },
            });
            Schemas.User.findById = async (id) => {
                if (id === 'u-bug1-inact') return { id, name: 'Dr Partial Join', status: 'INACTIVE' };
                return { id, name: 'Pat', status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana' };
            };
            let res = createMockRes();
            await problemRequestController.suggestDentist({ params: { id: 'req-bug1' }, body: { dentistId: 'doc-bug1-a' }, user: adminUser }, res);
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body.code, 'DOCTOR_INACTIVE');
            assert.strictEqual(res.body.user, undefined);

            // 6b. Linked user deleted via status DELETED / deleted_at -> 409 DOCTOR_INACTIVE
            Schemas.Dentist.findById = async () => ({
                id: 'doc-bug1-b',
                user_id: 'u-bug1-del',
                verification_status: 'APPROVED',
                is_available: true,
                users: { id: 'u-bug1-del', status: 'ACTIVE' },
            });
            // Case b1: deleted_at on dentist.users
            Schemas.Dentist.findById = async () => ({
                id: 'doc-bug1-b',
                user_id: 'u-bug1-del',
                verification_status: 'APPROVED',
                is_available: true,
                users: { id: 'u-bug1-del', status: 'ACTIVE', deleted_at: '2026-12-15T00:00:00Z' },
            });
            res = createMockRes();
            await problemRequestController.suggestDentist({ params: { id: 'req-bug1' }, body: { dentistId: 'doc-bug1-b' }, user: adminUser }, res);
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body.code, 'DOCTOR_INACTIVE');

            // 6c. Missing linked-user status everywhere (undefined / empty) must NOT default to ACTIVE
            Schemas.Dentist.findById = async () => ({
                id: 'doc-bug1-c',
                user_id: 'u-bug1-missing-status',
                verification_status: 'APPROVED',
                is_available: true,
                users: { name: 'Dr No Status' },
            });
            Schemas.User.findById = async (id) => {
                if (id === 'u-bug1-missing-status') return { id, name: 'Dr No Status' };
                return { id, name: 'Pat', status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana' };
            };
            res = createMockRes();
            await problemRequestController.suggestDentist({ params: { id: 'req-bug1' }, body: { dentistId: 'doc-bug1-c' }, user: adminUser }, res);
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body.code, 'DOCTOR_INACTIVE');

            // 6d. Active, approved doctor with joined status ACTIVE succeeds -> 200
            Schemas.Dentist.findById = async () => ({
                id: 'doc-bug1-d',
                user_id: 'u-bug1-active',
                name: 'Dr Active Joined',
                verification_status: 'APPROVED',
                is_available: true,
                users: { id: 'u-bug1-active', status: 'ACTIVE', name: 'Dr Active Joined' },
            });
            Schemas.PatientProblemRequest.atomicAssignDoctor = async (id, { updateData }) => ({ id, ...updateData });
            Schemas.DentistSuggestion.create = async (p) => p;
            Schemas.Notification.create = async (p) => p;
            Schemas.PatientAssignmentHistory.recordAssignment = async (p) => p;
            res = createMockRes();
            await problemRequestController.suggestDentist({ params: { id: 'req-bug1' }, body: { dentistId: 'doc-bug1-d' }, user: adminUser }, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);

            restoreAll();
        });

        await test('7. Bug 1 model join regression: Dentist.findById/findOne/find request users(...status...) in Supabase select', async () => {
            const capturedSelects = [];
            const mockDentistUuid = '11111111-1111-4111-8111-111111111111';
            const mockUserUuid = '22222222-2222-4222-8222-222222222222';
            const sampleRow = {
                id: mockDentistUuid,
                user_id: mockUserUuid,
                users: { id: mockUserUuid, status: 'INACTIVE', name: 'Dr Test' },
            };
            supabaseAdmin.from = (table) => ({
                select(cols) {
                    capturedSelects.push({ table, cols });
                    return this;
                },
                eq() { return this; },
                ilike() { return this; },
                or() { return this; },
                in() { return this; },
                limit() { return this; },
                order() { return this; },
                async maybeSingle() {
                    return { data: sampleRow, error: null };
                },
                then(resolve) {
                    return Promise.resolve({ data: [sampleRow], error: null }).then(resolve);
                },
            });

            const one = await Schemas.Dentist.findById(mockDentistUuid);
            assert(one && one.users, 'Expected Dentist.findById to return row with joined users');
            assert.strictEqual(one.users.status, 'INACTIVE');
            await Schemas.Dentist.findOne({ id: mockDentistUuid });
            await Schemas.Dentist.find({});

            const dentistSelects = capturedSelects.filter((c) => c.table === 'dentists');
            assert(dentistSelects.length >= 3, 'Expected select calls from findById, findOne, and find');
            for (const s of dentistSelects) {
                assert(/\busers\([^)]*\bstatus\b[^)]*\)/.test(s.cols), `Dentist select missing users.status: ${s.cols}`);
                assert(!/\bis_deleted\b/.test(s.cols), `Dentist select must not query non-existent users.is_deleted column: ${s.cols}`);
            }
        });

        await test('8. Bug 2 regression: Synthetic dist-hyd / dist-warangal slugs resolve real UUID when available or fall back to null, preserving valid UUIDs and unavailable confirmation flow', async () => {
            const hydUuid = 'be5b9748-bd31-4f55-a399-b889a8067cba';
            const warangalUuid = '18a8480a-b8a6-4ab1-9936-a8da92a30820';
            const capturedPayloads = [];

            Schemas.PatientProblemRequest.findById = async () => ({
                id: 'req-bug2',
                patient_id: 'pat-hyd',
                problem_category: 'Root Canal',
                status: 'PENDING_ADMIN_REVIEW',
                suggested_dentist_id: null,
                updated_at: '2026-12-15T04:00:00Z',
            });
            Schemas.Dentist.findOne = async () => null;
            Schemas.Dentist.findById = async () => ({
                id: 'doc-bug2',
                user_id: 'u-doc-bug2',
                name: 'Dr Unavail',
                verification_status: 'APPROVED',
                is_available: false,
                availability_status: 'Unavailable',
                users: { id: 'u-doc-bug2', status: 'ACTIVE', name: 'Dr Unavail' },
            });
            Schemas.PatientProblemRequest.atomicAssignDoctor = async (id, { updateData }) => {
                capturedPayloads.push(updateData);
                return { id, ...updateData };
            };
            Schemas.DentistSuggestion.create = async (p) => p;
            Schemas.Notification.create = async (p) => p;
            Schemas.PatientAssignmentHistory.recordAssignment = async (p) => p;

            // 8a. Valid district UUID on patient -> stored directly
            Schemas.User.findById = async () => ({ id: 'pat-hyd', status: 'ACTIVE', district_id: hydUuid, district: 'Hyderabad', city: 'Hyderabad', state: 'Telangana' });
            Schemas.District.find = async () => [];
            let res = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-bug2' }, body: { dentistId: 'doc-bug2', confirmUnavailable: true }, user: adminUser },
                res
            );
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(capturedPayloads[0].district_id, hydUuid);
            assert.strictEqual(capturedPayloads[0].district, 'Hyderabad');

            // 8b. Synthetic 'dist-hyd' resolves canonical UUID via District.find instead of writing 'dist-hyd'
            Schemas.District.resolvePatientDistrictStrict = () => ({
                districtId: 'dist-hyd',
                districtName: 'Hyderabad',
                isVerified: true,
            });
            Schemas.User.findById = async () => ({ id: 'pat-hyd', status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana' });
            Schemas.District.find = async () => [{ id: hydUuid, name: 'Hyderabad', legacy_id: 'dist-hyd', is_active: true }];
            // Also confirm without confirmUnavailable still returns 409 confirmation prompt
            res = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-bug2' }, body: { dentistId: 'doc-bug2' }, user: adminUser },
                res
            );
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body.code, 'DOCTOR_UNAVAILABLE');
            assert.strictEqual(res.body.requiresConfirmation, true);

            // Now confirmUnavailable: true succeeds and stores canonical UUID
            res = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-bug2' }, body: { dentistId: 'doc-bug2', confirmUnavailable: true }, user: adminUser },
                res
            );
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(capturedPayloads[1].district_id, hydUuid);
            assert.strictEqual(capturedPayloads[1].district, 'Hyderabad');

            // 8c. Synthetic 'dist-warangal' with no matching DB UUID row -> safe null in district_id, district name preserved, zero UUID error
            Schemas.District.resolvePatientDistrictStrict = () => ({
                districtId: 'dist-warangal',
                districtName: 'Warangal',
                isVerified: true,
            });
            Schemas.User.findById = async () => ({ id: 'pat-wgl', status: 'ACTIVE', city: 'Warangal', state: 'Telangana' });
            Schemas.District.find = async () => [];
            res = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-bug2' }, body: { dentistId: 'doc-bug2', confirmUnavailable: true }, user: adminUser },
                res
            );
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(capturedPayloads[2].district_id, null);
            assert.strictEqual(capturedPayloads[2].district, 'Warangal');

            // 8d. Synthetic 'dist-warangal' with DB UUID row -> resolves warangalUuid cleanly
            Schemas.District.find = async () => [{ id: warangalUuid, name: 'Warangal', legacy_id: 'dist-warangal', is_active: true }];
            res = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-bug2' }, body: { dentistId: 'doc-bug2', confirmUnavailable: true }, user: adminUser },
                res
            );
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(capturedPayloads[3].district_id, warangalUuid);

            restoreAll();
        });

        await test('9. Bug 2 model defense-in-depth: atomicAssignDoctor strips dist-hyd/dist-warangal to null while preserving valid UUIDs and CAS guards', async () => {
            const seenUpdates = [];
            const validUuid = 'be5b9748-bd31-4f55-a399-b889a8067cba';
            supabaseAdmin.from = () => ({
                update(payload) {
                    seenUpdates.push(payload);
                    return this;
                },
                eq() { return this; },
                is() { return this; },
                select() { return this; },
                async maybeSingle() {
                    const last = seenUpdates[seenUpdates.length - 1];
                    return { data: { id: 'req-cas', ...last }, error: null };
                },
            });

            const resHyd = await Schemas.PatientProblemRequest.atomicAssignDoctor('req-cas', {
                expectedStatus: 'PENDING_ADMIN_REVIEW',
                expectedDentistId: null,
                updateData: { status: 'DENTIST_ASSIGNED', suggested_dentist_id: 'doc-1', district_id: 'dist-hyd', district: 'Hyderabad' },
            });
            assert.strictEqual(seenUpdates[0].district_id, null);
            assert.strictEqual(seenUpdates[0].district, 'Hyderabad');
            assert.strictEqual(resHyd.district_id, null);

            const resWgl = await Schemas.PatientProblemRequest.atomicAssignDoctor('req-cas', {
                expectedStatus: 'PENDING_ADMIN_REVIEW',
                expectedDentistId: null,
                updateData: { status: 'DENTIST_ASSIGNED', suggested_dentist_id: 'doc-1', district_id: 'dist-warangal', district: 'Warangal' },
            });
            assert.strictEqual(seenUpdates[1].district_id, null);
            assert.strictEqual(resWgl.district_id, null);

            const resValid = await Schemas.PatientProblemRequest.atomicAssignDoctor('req-cas', {
                expectedStatus: 'PENDING_ADMIN_REVIEW',
                expectedDentistId: null,
                updateData: { status: 'DENTIST_ASSIGNED', suggested_dentist_id: 'doc-1', district_id: validUuid, district: 'Hyderabad' },
            });
            assert.strictEqual(seenUpdates[2].district_id, validUuid);
            assert.strictEqual(resValid.district_id, validUuid);

            restoreAll();
        });

        await test('10. Cold-start unhydrated district cache: first request recognizes valid Hyderabad & Warangal UUIDs, handles dist-hyd & unknown fallback, enforces single-flight DB query, and enforces Sub-Admin jurisdiction', async () => {
            const hydUuid = 'be5b9748-bd31-4f55-a399-b889a8067cba';
            const warangalUuid = '18a8480a-b8a6-4ab1-9936-a8da92a30820';
            const dbDistrictRows = [
                { id: hydUuid, name: 'Hyderabad', state: 'Telangana', is_active: true },
                { id: warangalUuid, name: 'Warangal', state: 'Telangana', is_active: true },
            ];

            let districtsQueryCount = 0;
            const setupMockDbAndModels = ({ onAssign } = {}) => {
                supabaseAdmin.from = (table) => ({
                    select() { return this; },
                    eq() { return this; },
                    order() {
                        if (table === 'districts') {
                            districtsQueryCount++;
                            return new Promise((resolve) => {
                                setTimeout(() => resolve({ data: dbDistrictRows, error: null }), 15);
                            });
                        }
                        return Promise.resolve({ data: [], error: null });
                    },
                    maybeSingle() {
                        return Promise.resolve({ data: null, error: null });
                    },
                });
                Schemas.Dentist.findOne = async () => null;
                Schemas.Dentist.findById = async () => ({
                    id: 'doc-cold-1',
                    user_id: 'u-doc-cold-1',
                    name: 'Dr Cold Start',
                    verification_status: 'APPROVED',
                    is_available: true,
                    users: { id: 'u-doc-cold-1', status: 'ACTIVE', name: 'Dr Cold Start' },
                });
                Schemas.PatientProblemRequest.atomicAssignDoctor = async (id, { updateData }) => {
                    if (onAssign) onAssign(id, updateData);
                    return { id, ...updateData };
                };
                Schemas.DentistSuggestion.create = async (p) => p;
                Schemas.Notification.create = async (p) => p;
                Schemas.PatientAssignmentHistory.recordAssignment = async (p) => p;
            };

            // 10a. Valid Hyderabad UUID on VERY FIRST cold-start request + concurrent call share 1 DB query
            Schemas.District._resetCacheForTest();
            assert.strictEqual(Schemas.District.isCacheHydrated(), false);
            districtsQueryCount = 0;
            const assignedA = [];
            setupMockDbAndModels({ onAssign: (id, data) => assignedA.push({ id, ...data }) });
            Schemas.PatientProblemRequest.findById = async (id) => ({
                id,
                patient_id: 'pat-hyd-uuid',
                problem_category: 'Checkup',
                status: 'PENDING_ADMIN_REVIEW',
                suggested_dentist_id: null,
                updated_at: '2026-12-15T05:00:00Z',
            });
            Schemas.User.findById = async (id) => ({
                id,
                status: 'ACTIVE',
                district_id: hydUuid,
                city: 'Hyderabad',
                state: 'Telangana',
            });

            const [resHyd1, resHyd2] = await Promise.all([
                (() => {
                    const r = createMockRes();
                    return problemRequestController.suggestDentist({ params: { id: 'req-cold-hyd-1' }, body: { dentistId: 'doc-cold-1' }, user: adminUser }, r).then(() => r);
                })(),
                (() => {
                    const r = createMockRes();
                    return problemRequestController.suggestDentist({ params: { id: 'req-cold-hyd-2' }, body: { dentistId: 'doc-cold-1' }, user: adminUser }, r).then(() => r);
                })(),
            ]);
            assert.strictEqual(resHyd1.statusCode, 200);
            assert.strictEqual(resHyd2.statusCode, 200);
            assert.strictEqual(assignedA[0].district_id, hydUuid);
            assert.strictEqual(assignedA[0].district, 'Hyderabad');
            assert.strictEqual(assignedA[1].district_id, hydUuid);
            assert.strictEqual(districtsQueryCount, 1, 'Concurrent cold-start requests must share a single districts DB hydration query');
            assert.strictEqual(Schemas.District.isCacheHydrated(), true);

            // 10b. Valid Warangal UUID on fresh unhydrated cache
            Schemas.District._resetCacheForTest();
            assert.strictEqual(Schemas.District.isCacheHydrated(), false);
            const assignedB = [];
            setupMockDbAndModels({ onAssign: (id, data) => assignedB.push({ id, ...data }) });
            Schemas.User.findById = async (id) => ({
                id,
                status: 'ACTIVE',
                district_id: warangalUuid,
                city: 'Warangal',
                state: 'Telangana',
            });
            const resWgl = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-cold-wgl' }, body: { dentistId: 'doc-cold-1' }, user: adminUser },
                resWgl
            );
            assert.strictEqual(resWgl.statusCode, 200);
            assert.strictEqual(assignedB[0].district_id, warangalUuid);
            assert.strictEqual(assignedB[0].district, 'Warangal');

            // 10c. Synthetic dist-hyd on fresh unhydrated cache -> resolves canonical Hyderabad UUID cleanly
            Schemas.District._resetCacheForTest();
            const assignedC = [];
            setupMockDbAndModels({ onAssign: (id, data) => assignedC.push({ id, ...data }) });
            Schemas.User.findById = async (id) => ({
                id,
                status: 'ACTIVE',
                district_id: null,
                city: 'Hyderabad',
                state: 'Telangana',
                device_token: JSON.stringify({ district_id: 'dist-hyd' }),
            });
            const resDistHyd = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-cold-disthyd' }, body: { dentistId: 'doc-cold-1' }, user: adminUser },
                resDistHyd
            );
            assert.strictEqual(resDistHyd.statusCode, 200);
            assert.strictEqual(assignedC[0].district_id, hydUuid);
            assert.strictEqual(assignedC[0].district, 'Hyderabad');

            // 10d. Unknown district fallback on fresh unhydrated cache -> district_id null, Unassigned / Review
            Schemas.District._resetCacheForTest();
            const assignedD = [];
            setupMockDbAndModels({ onAssign: (id, data) => assignedD.push({ id, ...data }) });
            Schemas.User.findById = async (id) => ({
                id,
                status: 'ACTIVE',
                city: 'UnknownColdCity',
                state: '',
                pincode: '',
            });
            const resUnknown = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-cold-unknown' }, body: { dentistId: 'doc-cold-1' }, user: adminUser },
                resUnknown
            );
            assert.strictEqual(resUnknown.statusCode, 200);
            assert.strictEqual(assignedD[0].district_id, null);
            assert.strictEqual(assignedD[0].district, 'Unassigned / Review');

            // 10e. Sub-Admin jurisdiction on fresh unhydrated cache: Hyd Sub-Admin allowed Hyd UUID & dist-hyd; blocked Warangal UUID & unknown
            Schemas.District._resetCacheForTest();
            setupMockDbAndModels();
            const subAdminUser = { id: 'sub-cold-1', role: 'SUB_ADMIN', name: 'Sub Hyd', status: 'ACTIVE' };
            Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async () => [
                { id: hydUuid, district_id: hydUuid, name: 'Hyderabad' },
            ];

            // Allowed: Hyd UUID on first cold-start call
            Schemas.User.findById = async (id) => {
                if (id === 'sub-cold-1') return subAdminUser;
                return { id, status: 'ACTIVE', district_id: hydUuid, city: 'Hyderabad', state: 'Telangana' };
            };
            const resSubHydUuid = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-sub-hyd-uuid' }, body: { dentistId: 'doc-cold-1' }, user: subAdminUser },
                resSubHydUuid
            );
            assert.strictEqual(resSubHydUuid.statusCode, 200);

            // Allowed: dist-hyd on fresh unhydrated cache
            Schemas.District._resetCacheForTest();
            setupMockDbAndModels();
            Schemas.User.findById = async (id) => {
                if (id === 'sub-cold-1') return subAdminUser;
                return { id, status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana', device_token: JSON.stringify({ district_id: 'dist-hyd' }) };
            };
            const resSubDistHyd = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-sub-disthyd' }, body: { dentistId: 'doc-cold-1' }, user: subAdminUser },
                resSubDistHyd
            );
            assert.strictEqual(resSubDistHyd.statusCode, 200);

            // Denied: Warangal UUID on fresh unhydrated cache -> 403 DISTRICT_ACCESS_DENIED
            Schemas.District._resetCacheForTest();
            setupMockDbAndModels();
            Schemas.User.findById = async (id) => {
                if (id === 'sub-cold-1') return subAdminUser;
                return { id, status: 'ACTIVE', district_id: warangalUuid, city: 'Warangal', state: 'Telangana' };
            };
            const resSubWgl = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-sub-wgl' }, body: { dentistId: 'doc-cold-1' }, user: subAdminUser },
                resSubWgl
            );
            assert.strictEqual(resSubWgl.statusCode, 403);
            assert.strictEqual(resSubWgl.body.code, 'DISTRICT_ACCESS_DENIED');

            // Denied: Unknown district -> 403 DISTRICT_ACCESS_DENIED
            Schemas.User.findById = async (id) => {
                if (id === 'sub-cold-1') return subAdminUser;
                return { id, status: 'ACTIVE', city: 'UnknownColdCity', state: '' };
            };
            const resSubUnk = createMockRes();
            await problemRequestController.suggestDentist(
                { params: { id: 'req-sub-unk' }, body: { dentistId: 'doc-cold-1' }, user: subAdminUser },
                resSubUnk
            );
            assert.strictEqual(resSubUnk.statusCode, 403);
            assert.strictEqual(resSubUnk.body.code, 'DISTRICT_ACCESS_DENIED');
        });
    } finally {
        restoreAll();
    }

    console.log(`\nAdmin Assign Requests Safety Tests Completed: ${passed}/10 passed.`);
}

run();
