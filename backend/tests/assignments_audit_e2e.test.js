const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const assignmentController = require('../src/controllers/assignmentController');
const problemRequestController = require('../src/controllers/problemRequestController');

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

    const orig = {
        prFind: Schemas.PatientProblemRequest.find,
        prFindById: Schemas.PatientProblemRequest.findById,
        prAtomicAssign: Schemas.PatientProblemRequest.atomicAssignDoctor,
        dentistFind: Schemas.Dentist.find,
        dentistFindById: Schemas.Dentist.findById,
        dentistFindOne: Schemas.Dentist.findOne,
        userFind: Schemas.User.find,
        userFindOne: Schemas.User.findOne,
        userFindById: Schemas.User.findById,
        clinicFind: Schemas.Clinic.find,
        histGet: Schemas.PatientAssignmentHistory.getHistory,
        histForPatient: Schemas.PatientAssignmentHistory.getHistoryForPatient,
        histRecord: Schemas.PatientAssignmentHistory.recordAssignment,
        histStats: Schemas.PatientAssignmentHistory.getStatistics,
        suggCreate: Schemas.DentistSuggestion.create,
        suggMarkReassigned: Schemas.DentistSuggestion.markPreviousReassigned,
        notifCreate: Schemas.Notification.create,
        districtFind: Schemas.District.find,
        districtResolveStrict: Schemas.District.resolvePatientDistrictStrict,
        subAdminGetDistricts: Schemas.SubAdminDistrict.getDistrictsForSubAdmin,
    };

    const restoreAll = () => {
        Schemas.PatientProblemRequest.find = orig.prFind;
        Schemas.PatientProblemRequest.findById = orig.prFindById;
        Schemas.PatientProblemRequest.atomicAssignDoctor = orig.prAtomicAssign;
        Schemas.Dentist.find = orig.dentistFind;
        Schemas.Dentist.findById = orig.dentistFindById;
        Schemas.Dentist.findOne = orig.dentistFindOne;
        Schemas.User.find = orig.userFind;
        Schemas.User.findOne = orig.userFindOne;
        Schemas.User.findById = orig.userFindById;
        Schemas.Clinic.find = orig.clinicFind;
        Schemas.PatientAssignmentHistory.getHistory = orig.histGet;
        Schemas.PatientAssignmentHistory.getHistoryForPatient = orig.histForPatient;
        Schemas.PatientAssignmentHistory.recordAssignment = orig.histRecord;
        Schemas.PatientAssignmentHistory.getStatistics = orig.histStats;
        Schemas.DentistSuggestion.create = orig.suggCreate;
        Schemas.DentistSuggestion.markPreviousReassigned = orig.suggMarkReassigned;
        Schemas.Notification.create = orig.notifCreate;
        Schemas.District.find = orig.districtFind;
        Schemas.District.resolvePatientDistrictStrict = orig.districtResolveStrict;
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = orig.subAdminGetDistricts;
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

    console.log('Running GS Health Assignments & Audit End-to-End Tests...');

    const hydDistrictId = '11111111-1111-4111-8111-111111111111';
    const wglDistrictId = '22222222-2222-4222-8222-222222222222';
    const raviId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
    const sitaId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';
    const docAId = 'dddddddd-dddd-4ddd-8ddd-ddddddddddd1';
    const docAUserId = 'uuuuuuuu-uuuu-4uuu-8uuu-uuuuuuuuuuu1';
    const docBId = 'dddddddd-dddd-4ddd-8ddd-ddddddddddd2';
    const docBUserId = 'uuuuuuuu-uuuu-4uuu-8uuu-uuuuuuuuuuu2';
    const clinicAId = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1';
    const clinicBId = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2';
    const reqRaviId = 'rrrrrrrr-rrrr-4rrr-8rrr-rrrrrrrrrrr1';
    const reqDoneId = 'rrrrrrrr-rrrr-4rrr-8rrr-rrrrrrrrrrr2';

    const buildFixtures = () => {
        const users = [
            { id: raviId, name: 'Ravi Kumar', phone: '+919876543210', email: 'ravi@test.com', role: 'Patient', city: 'Hyderabad', district: 'Hyderabad', district_id: hydDistrictId, state: 'Telangana', status: 'ACTIVE' },
            { id: sitaId, name: 'Sita Devi', phone: '+919876543211', email: 'sita@test.com', role: 'Patient', city: 'Warangal', district: 'Warangal', district_id: wglDistrictId, state: 'Telangana', status: 'ACTIVE' },
        ];
        const clinics = [
            { id: clinicAId, clinic_name: 'Care Dental & Health Clinic', location: 'Hyderabad' },
            { id: clinicBId, clinic_name: 'Metro Specialty Hospital', location: 'Hyderabad' },
        ];
        const doctors = [
            { id: docAId, user_id: docAUserId, clinic_id: clinicAId, name: 'Dr. Doctor A', speciality: 'Cardiology', verification_status: 'APPROVED', is_available: true, status: 'Available', users: { id: docAUserId, name: 'Dr. Doctor A', status: 'ACTIVE', is_deleted: false }, clinics: clinics[0] },
            { id: docBId, user_id: docBUserId, clinic_id: clinicBId, name: 'Dr. Doctor B', speciality: 'Neurology', verification_status: 'APPROVED', is_available: true, status: 'Available', users: { id: docBUserId, name: 'Dr. Doctor B', status: 'ACTIVE', is_deleted: false }, clinics: clinics[1] },
        ];
        const requests = [
            {
                id: reqRaviId,
                patient_id: raviId,
                patient_name: 'Ravi Kumar',
                patient_phone: '+919876543210',
                problem_category: 'Chest Pain & Consultation',
                problem_description: 'Recurring discomfort',
                city: 'Hyderabad',
                district: 'Hyderabad',
                district_id: hydDistrictId,
                state: 'Telangana',
                status: 'PENDING_ADMIN_REVIEW',
                suggested_dentist_id: null,
                created_at: '2026-12-15T09:00:00Z',
                updated_at: '2026-12-15T09:00:00Z',
            },
            {
                id: reqDoneId,
                patient_id: sitaId,
                patient_name: 'Sita Devi',
                patient_phone: '+919876543211',
                problem_category: 'General Checkup',
                city: 'Warangal',
                district: 'Warangal',
                district_id: wglDistrictId,
                state: 'Telangana',
                status: 'COMPLETED',
                suggested_dentist_id: docAId,
                created_at: '2026-12-14T09:00:00Z',
                updated_at: '2026-12-14T11:00:00Z',
            },
        ];
        const history = [];
        const suggestions = [];
        const notifications = [];
        let assignSeq = 0;

        Schemas.User.find = async (q = {}) => {
            if (q && q.role === 'Patient') return users.filter(u => u.role === 'Patient');
            return users;
        };
        Schemas.User.findOne = async (q = {}) => {
            const orList = Array.isArray(q.$or) ? q.$or : [q];
            for (const clause of orList) {
                if (clause?.id) {
                    const hit = users.find(u => u.id === clause.id);
                    if (hit) return hit;
                }
            }
            return null;
        };
        Schemas.User.findById = async (id) => users.find(u => u.id === id) || null;
        Schemas.Clinic.find = async () => clinics;
        Schemas.Dentist.find = async () => doctors;
        Schemas.Dentist.findById = async (id) => doctors.find(d => d.id === id || d.user_id === id) || null;
        Schemas.Dentist.findOne = async (q = {}) => {
            const orList = Array.isArray(q.$or) ? q.$or : [q];
            for (const clause of orList) {
                if (!clause) continue;
                const hit = doctors.find(d =>
                    (clause.id && d.id === clause.id) ||
                    (clause._id && d.id === clause._id) ||
                    (clause.user_id && d.user_id === clause.user_id)
                );
                if (hit) return hit;
            }
            return null;
        };
        Schemas.District.find = async () => [
            { id: hydDistrictId, name: 'Hyderabad', state: 'Telangana', is_active: true },
            { id: wglDistrictId, name: 'Warangal', state: 'Telangana', is_active: true },
        ];
        Schemas.District.resolvePatientDistrictStrict = (p) => {
            if (String(p.district || p.city || '').toLowerCase().includes('warangal')) {
                return { districtId: wglDistrictId, districtName: 'Warangal', isVerified: true };
            }
            return { districtId: hydDistrictId, districtName: 'Hyderabad', isVerified: true };
        };
        Schemas.PatientProblemRequest.find = async (q = {}) => {
            return requests.filter(r => {
                if (q.patient_id) {
                    const list = q.patient_id.$in || [q.patient_id];
                    if (!list.includes(r.patient_id)) return false;
                }
                if (q.suggested_dentist_id) {
                    const list = q.suggested_dentist_id.$in || [q.suggested_dentist_id];
                    if (!list.includes(r.suggested_dentist_id)) return false;
                }
                if (q.status && r.status !== q.status) return false;
                return true;
            });
        };
        Schemas.PatientProblemRequest.findById = async (id) => requests.find(r => r.id === id) || null;
        Schemas.PatientProblemRequest.atomicAssignDoctor = async (id, { expectedStatus, expectedDentistId, updateData }) => {
            const idx = requests.findIndex(r => r.id === id);
            if (idx === -1) return null;
            const cur = requests[idx];
            if (expectedStatus && cur.status !== expectedStatus) return null;
            if (expectedDentistId && cur.suggested_dentist_id !== expectedDentistId) return null;
            const updated = { ...cur, ...updateData, updated_at: new Date(Date.now() + assignSeq * 1000).toISOString() };
            requests[idx] = updated;
            return updated;
        };
        Schemas.DentistSuggestion.create = async (row) => {
            const created = { id: `sugg-${suggestions.length + 1}`, ...row };
            suggestions.push(created);
            return created;
        };
        Schemas.DentistSuggestion.markPreviousReassigned = async (requestId, newDentistId) => {
            for (const s of suggestions) {
                if (s.request_id === requestId && s.dentist_id !== newDentistId && s.status !== 'REASSIGNED') {
                    s.status = 'REASSIGNED';
                }
            }
        };
        Schemas.Notification.create = async (n) => {
            const row = { id: `notif-${notifications.length + 1}`, ...n };
            notifications.push(row);
            return row;
        };
        Schemas.PatientAssignmentHistory.recordAssignment = async (payload) => {
            assignSeq++;
            const row = {
                id: `hist-${assignSeq}`,
                ...payload,
                patient_id: payload.patient_id || payload.patientId,
                doctor_id: payload.doctor_id || payload.doctorId || payload.dentistId,
                previous_assignment_id: payload.previous_assignment_id || payload.previousAssignmentId || null,
                request_id: payload.request_id || payload.requestId || null,
                district_id: payload.district_id || payload.districtId || null,
                district_name: payload.district_name || payload.districtName || 'Hyderabad',
                assignment_source: payload.assignment_source || payload.assignmentSource || 'MAIN_ADMIN_ASSIGNMENT',
                assigned_by_name: payload.assigned_by_name || payload.assignedByName || 'Main Admin',
                assignment_reason: payload.assignment_reason || payload.reason || '',
                created_at: new Date(Date.UTC(2026, 11, 15, 10, assignSeq, 0)).toISOString(),
            };
            history.push(row);
            return row;
        };
        Schemas.PatientAssignmentHistory.getHistory = async (filters = {}) => {
            return history.filter(h => {
                if (filters.patientId && h.patient_id !== filters.patientId) return false;
                if (filters.doctorId && h.doctor_id !== filters.doctorId) return false;
                if (filters.districtId && filters.districtId !== 'All' && h.district_id !== filters.districtId) return false;
                if (filters.assignmentSource && h.assignment_source !== filters.assignmentSource) return false;
                if (filters.status && h.status !== filters.status) return false;
                return true;
            }).sort((a, b) => new Date(b.created_at) - new Date(a.created_at));
        };
        Schemas.PatientAssignmentHistory.getHistoryForPatient = async (pid) => {
            return history.filter(h => h.patient_id === pid).sort((a, b) => new Date(a.created_at) - new Date(b.created_at));
        };
        Schemas.PatientAssignmentHistory.getStatistics = async () => {
            const patientSet = new Set(history.map(h => h.patient_id));
            return {
                totalAssignments: history.length,
                totalAssignedPatients: patientSet.size,
                directBookings: history.filter(h => h.assignment_source === 'PATIENT_DIRECT_BOOKING').length,
                adminAssignments: history.filter(h => h.assignment_source === 'MAIN_ADMIN_ASSIGNMENT').length,
                subAdminAssignments: history.filter(h => h.assignment_source === 'SUB_ADMIN_ASSIGNMENT').length,
            };
        };

        return { users, clinics, doctors, requests, history, suggestions, notifications };
    };

    await test('E2E Scenarios 1-7: Ravi -> Doctor A -> Reassign Doctor B updates Admin Current/History, Doctor queues, Patient view & notifications', async () => {
        const fx = buildFixtures();
        const adminReqBase = { user: { id: 'admin-1', name: 'Main Admin', role: 'ADMIN' } };

        // 1. Assign Patient Ravi to Doctor A
        const resAssign = createMockRes();
        await problemRequestController.suggestDentist({
            ...adminReqBase,
            params: { id: reqRaviId },
            body: { dentistId: docAId, notes: 'Initial specialist match' },
        }, resAssign);
        assert.strictEqual(resAssign.statusCode, 200);
        assert.strictEqual(resAssign.body.success, true);
        assert.strictEqual(fx.history.length, 1);

        // Verify Doctor A sees Ravi in active queue
        const resDocABefore = createMockRes();
        await problemRequestController.getDentistAssignedRequests({
            user: { id: docAUserId, role: 'Dentist', name: 'Dr. Doctor A' },
            query: {},
        }, resDocABefore);
        assert.strictEqual(resDocABefore.statusCode, 200);
        const docARaviReqBefore = resDocABefore.body.requests.find(r => r.id === reqRaviId);
        assert.ok(docARaviReqBefore, 'Doctor A queue must include Ravi active request');
        assert.strictEqual(docARaviReqBefore.patientName, 'Ravi Kumar');

        // Verify Patient Ravi sees Doctor A on /patient/problem-requests with doctor name & clinic
        const resPatBefore = createMockRes();
        await problemRequestController.getPatientProblemRequests({
            user: { id: raviId, role: 'Patient', name: 'Ravi Kumar' },
            query: { patientId: raviId },
        }, resPatBefore);
        assert.strictEqual(resPatBefore.statusCode, 200);
        assert.strictEqual(resPatBefore.body.requests[0].assigned_doctor_name, 'Dr. Doctor A');
        assert.strictEqual(resPatBefore.body.requests[0].assigned_doctor_clinic, 'Care Dental & Health Clinic');

        // 2. Reassign Ravi from Doctor A to Doctor B via /patient-assignments/reassign
        const resReassign = createMockRes();
        await assignmentController.reassignPatient({
            ...adminReqBase,
            body: {
                previousAssignmentId: fx.history[0].id,
                patientId: raviId,
                newDoctorId: docBId,
                requestId: reqRaviId,
                reason: 'Doctor A unavailable; reassigned to Dr. Doctor B',
            },
        }, resReassign);
        assert.strictEqual(resReassign.statusCode, 200);
        assert.strictEqual(resReassign.body.success, true);
        assert.strictEqual(fx.history.length, 2, 'Historical assignment must remain preserved alongside reassignment');
        assert.strictEqual(fx.suggestions[0].status, 'REASSIGNED', 'Previous dentist suggestion must be marked REASSIGNED');

        // Verify 3-way notifications: Patient Ravi, Previous Doctor A, New Doctor B
        const notifiedIds = new Set(fx.notifications.map(n => n.recipient_id));
        assert.ok(notifiedIds.has(raviId), 'Patient notified');
        assert.ok(notifiedIds.has(docAUserId) || notifiedIds.has(docAId), 'Previous Doctor A notified');
        assert.ok(notifiedIds.has(docBUserId) || notifiedIds.has(docBId), 'New Doctor B notified');

        // Verify Doctor A loses Ravi immediately and Doctor B sees Ravi
        const resDocAAfter = createMockRes();
        await problemRequestController.getDentistAssignedRequests({
            user: { id: docAUserId, role: 'Dentist', name: 'Dr. Doctor A' },
            query: {},
        }, resDocAAfter);
        assert.strictEqual(
            resDocAAfter.body.requests.some(r => r.id === reqRaviId),
            false,
            'Doctor A queue must no longer include Ravi after reassignment'
        );

        const resDocBAfter = createMockRes();
        await problemRequestController.getDentistAssignedRequests({
            user: { id: docBUserId, role: 'Dentist', name: 'Dr. Doctor B' },
            query: {},
        }, resDocBAfter);
        const docBRaviReqAfter = resDocBAfter.body.requests.find(r => r.id === reqRaviId);
        assert.ok(docBRaviReqAfter, 'Doctor B queue must show Ravi after reassignment');
        assert.strictEqual(docBRaviReqAfter.patientName, 'Ravi Kumar');

        // Verify Patient Ravi sees Doctor B (never Doctor A as current) + chronological timeline
        const resPatAfter = createMockRes();
        await problemRequestController.getPatientProblemRequests({
            user: { id: raviId, role: 'Patient', name: 'Ravi Kumar' },
            query: { patientId: raviId },
        }, resPatAfter);
        assert.strictEqual(resPatAfter.body.requests[0].assigned_doctor_name, 'Dr. Doctor B');
        assert.strictEqual(resPatAfter.body.requests[0].assigned_doctor_clinic, 'Metro Specialty Hospital');

        const resPatTimeline = createMockRes();
        await assignmentController.getPatientTimeline({
            user: { id: raviId, role: 'Patient', name: 'Ravi Kumar' },
            params: { patientId: raviId },
        }, resPatTimeline);
        assert.strictEqual(resPatTimeline.statusCode, 200);
        assert.strictEqual(resPatTimeline.body.timeline.length, 2);
        assert.strictEqual(resPatTimeline.body.timeline[1].doctor_name, 'Dr. Doctor B');
        assert.strictEqual(resPatTimeline.body.timeline[1].previous_doctor_name, 'Dr. Doctor A');
        assert.strictEqual(resPatTimeline.body.timeline[1].clinic_name, 'Metro Specialty Hospital');
        assert.strictEqual(resPatTimeline.body.timeline[1].is_superseded, false);
        assert.strictEqual(resPatTimeline.body.timeline[0].is_superseded, true);

        // Verify enriched /patient-assignments/history & server-side search by patient name 'Ravi'
        const resHistoryAll = createMockRes();
        await assignmentController.getAssignmentHistory({
            ...adminReqBase,
            query: { search: 'Ravi' },
        }, resHistoryAll);
        assert.strictEqual(resHistoryAll.statusCode, 200);
        assert.strictEqual(resHistoryAll.body.history.length, 2);
        const latestRow = resHistoryAll.body.history[0];
        assert.strictEqual(latestRow.patient_name, 'Ravi Kumar');
        assert.strictEqual(latestRow.patient_phone, '+919876543210');
        assert.strictEqual(latestRow.doctor_name, 'Dr. Doctor B');
        assert.strictEqual(latestRow.previous_doctor_name, 'Dr. Doctor A');
        assert.strictEqual(latestRow.is_superseded, false);
        assert.strictEqual(resHistoryAll.body.history[1].is_superseded, true);

        // Verify /admin/reports/assignment-statistics includes Current & Reassigned counts
        const resStats = createMockRes();
        await assignmentController.getAssignmentStatistics(adminReqBase, resStats);
        assert.strictEqual(resStats.statusCode, 200);
        assert.strictEqual(resStats.body.statistics.totalAssignments, 2);
        assert.strictEqual(resStats.body.statistics.currentAssignments, 1);
        assert.strictEqual(resStats.body.statistics.reassignedCases, 1);
    });

    await test('Scenarios 8-10: Completed request blocked, Sub-Admin district scoping enforced, Direct booking reassign rejected', async () => {
        const fx = buildFixtures();
        fx.history.push({
            id: 'hist-direct-1',
            patient_id: sitaId,
            doctor_id: docAId,
            district_id: wglDistrictId,
            district_name: 'Warangal',
            assignment_source: 'PATIENT_DIRECT_BOOKING',
            status: 'ASSIGNED',
            request_id: null,
            created_at: '2026-12-15T08:00:00Z',
        });

        // Completed request reassignment blocked with 409
        const resCompleted = createMockRes();
        await assignmentController.reassignPatient({
            user: { id: 'admin-1', name: 'Main Admin', role: 'ADMIN' },
            body: { patientId: sitaId, newDoctorId: docBId, requestId: reqDoneId, reason: 'Try completed' },
        }, resCompleted);
        assert.strictEqual(resCompleted.statusCode, 409);

        // Direct booking without request_id blocked with 400 REQUEST_ID_REQUIRED
        const resDirect = createMockRes();
        await assignmentController.reassignPatient({
            user: { id: 'admin-1', name: 'Main Admin', role: 'ADMIN' },
            body: { previousAssignmentId: 'hist-direct-1', patientId: sitaId, newDoctorId: docBId, reason: 'Try direct' },
        }, resDirect);
        assert.strictEqual(resDirect.statusCode, 400);
        assert.strictEqual(resDirect.body.code, 'REQUEST_ID_REQUIRED');

        // Sub-Admin scoped strictly to Hyderabad does NOT see Warangal patient in getAssignmentHistory and gets 403 on Warangal patient timeline
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async () => [{ id: hydDistrictId, name: 'Hyderabad' }];
        const resSubHist = createMockRes();
        await assignmentController.getAssignmentHistory({
            user: { id: 'sub-hyd-1', role: 'Sub-Admin', name: 'Hyd Coord' },
            query: {},
        }, resSubHist);
        assert.strictEqual(resSubHist.statusCode, 200);
        assert.strictEqual(resSubHist.body.history.length, 0, 'Hyderabad Sub-Admin must not see Warangal history');

        const resSubCrossTimeline = createMockRes();
        await assignmentController.getPatientTimeline({
            user: { id: 'sub-hyd-1', role: 'Sub-Admin', name: 'Hyd Coord' },
            params: { patientId: sitaId },
        }, resSubCrossTimeline);
        assert.strictEqual(resSubCrossTimeline.statusCode, 403);
        assert.strictEqual(resSubCrossTimeline.body.code, 'DISTRICT_ACCESS_DENIED');

        // Cross-patient timeline access strictly rejected
        const resCrossPat = createMockRes();
        await assignmentController.getPatientTimeline({
            user: { id: raviId, role: 'Patient', name: 'Ravi Kumar' },
            params: { patientId: sitaId },
        }, resCrossPat);
        assert.strictEqual(resCrossPat.statusCode, 403);
    });

    console.log(`\nAssignments & Audit E2E Tests Summary: ${passed} passed.`);
}

run().catch((err) => {
    console.error(err);
    process.exit(1);
});
