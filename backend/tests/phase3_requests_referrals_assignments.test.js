const test = require('node:test');
const assert = require('node:assert/strict');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_phase3_requests_referrals_secret';

const supabaseConfig = require('../src/config/supabase');

const IDS = {
    patient: '11110000-0000-4000-8000-000000000001',
    coordinator: '22220000-0000-4000-8000-000000000001',
    doctorUserA: '33330000-0000-4000-8000-000000000001',
    doctorA: '44440000-0000-4000-8000-000000000001',
    doctorUserB: '33330000-0000-4000-8000-000000000002',
    doctorB: '44440000-0000-4000-8000-000000000002',
    districtHyd: '55550000-0000-4000-8000-000000000001',
    reqAccept: '66660000-0000-4000-8000-000000000001',
    reqDecline: '66660000-0000-4000-8000-000000000002',
    referral1: '77770000-0000-4000-8000-000000000001',
};

const flags = { failProblemRequestUpdate: false };

const dbState = {
    users: [
        { id: IDS.patient, name: 'Anu Patient', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', district: 'Hyderabad', phone: '9000040001' },
        { id: IDS.coordinator, name: 'Hyd Coord', role: 'COORDINATOR', status: 'ACTIVE', phone: '9000040002' },
        { id: IDS.doctorUserA, name: 'Dr. Ravi', role: 'DOCTOR', status: 'ACTIVE', phone: '9000040003' },
        { id: IDS.doctorUserB, name: 'Dr. Sita', role: 'DOCTOR', status: 'ACTIVE', phone: '9000040004' },
    ],
    districts: [
        { id: IDS.districtHyd, name: 'Hyderabad', state: 'Telangana', legacy_id: 'dist-hyd', is_active: true },
    ],
    sub_admin_districts: [
        {
            id: 'sd-1',
            sub_admin_user_id: IDS.coordinator,
            district_id: IDS.districtHyd,
            districts: { id: IDS.districtHyd, name: 'Hyderabad', state: 'Telangana', legacy_id: 'dist-hyd', is_active: true },
        },
    ],
    dentists: [
        { id: IDS.doctorA, user_id: IDS.doctorUserA, speciality: 'Orthodontics', verification_status: 'APPROVED', availability_status: 'Available', users: { id: IDS.doctorUserA, name: 'Dr. Ravi', status: 'ACTIVE' } },
        { id: IDS.doctorB, user_id: IDS.doctorUserB, speciality: 'Cardiology', verification_status: 'APPROVED', availability_status: 'Available', users: { id: IDS.doctorUserB, name: 'Dr. Sita', status: 'ACTIVE' } },
    ],
    patient_problem_requests: [],
    dentist_suggestions: [],
    patient_assignment_history: [],
    referrals: [],
    notifications: [],
};

function resetState() {
    flags.failProblemRequestUpdate = false;
    dbState.patient_problem_requests = [
        {
            id: IDS.reqAccept,
            patient_id: IDS.patient,
            patient_name: 'Anu Patient',
            problem_category: 'Cardiology',
            status: 'DENTIST_ASSIGNED',
            suggested_dentist_id: IDS.doctorB,
            admin_notes: 'Reviewing\nCOORD_META:{"escalationType":"COORDINATOR_ASSISTANCE","coordinatorStatus":"DOCTOR_IDENTIFIED"}',
        },
        {
            id: IDS.reqDecline,
            patient_id: IDS.patient,
            patient_name: 'Anu Patient',
            problem_category: 'Orthodontics',
            status: 'DENTIST_ASSIGNED',
            suggested_dentist_id: IDS.doctorB,
            admin_notes: 'Assigned to Dr. Sita',
        },
    ];
    dbState.dentist_suggestions = [
        { id: 'sug-1', request_id: IDS.reqAccept, dentist_id: IDS.doctorA, status: 'REASSIGNED', notes: 'Prev' },
        { id: 'sug-2', request_id: IDS.reqAccept, dentist_id: IDS.doctorB, status: 'SUGGESTED', notes: 'Current' },
        { id: 'sug-3', request_id: IDS.reqDecline, dentist_id: IDS.doctorA, status: 'REASSIGNED', notes: 'Prev' },
        { id: 'sug-4', request_id: IDS.reqDecline, dentist_id: IDS.doctorB, status: 'SUGGESTED', notes: 'Current' },
    ];
    dbState.patient_assignment_history = [
        { id: 'pah-1', patient_id: IDS.patient, doctor_id: IDS.doctorB, request_id: IDS.reqAccept, status: 'ASSIGNED' },
        { id: 'pah-2', patient_id: IDS.patient, doctor_id: IDS.doctorB, request_id: IDS.reqDecline, status: 'ASSIGNED' },
    ];
    dbState.referrals = [
        { id: IDS.referral1, referred_patient_id: IDS.patient, doctor_id: IDS.doctorUserA, status: 'Accepted' },
    ];
    dbState.notifications = [];
}

function makeQueryBuilder(table) {
    const state = { mode: 'select', filters: [], payload: null, singleRow: false };
    const builder = {
        select() { return builder; },
        insert(payload) {
            state.mode = 'insert';
            state.payload = Array.isArray(payload) ? payload[0] : payload;
            return builder;
        },
        update(payload) {
            state.mode = 'update';
            state.payload = payload;
            return builder;
        },
        delete() { state.mode = 'delete'; return builder; },
        eq(col, val) {
            state.filters.push((row) => String(row?.[col] ?? '') === String(val ?? ''));
            return builder;
        },
        in(col, vals) {
            const set = new Set((vals || []).map(String));
            state.filters.push((row) => set.has(String(row?.[col] ?? '')));
            return builder;
        },
        or(expr) {
            const parts = String(expr || '').split(',').map((s) => s.trim()).filter(Boolean);
            state.filters.push((row) => parts.some((p) => {
                const m = p.match(/^([a-zA-Z0-9_]+)\.eq\.(.+)$/);
                return m ? String(row?.[m[1]] ?? '') === String(m[2]) : false;
            }));
            return builder;
        },
        order() { return builder; },
        limit() { return builder; },
        single() { state.singleRow = true; return builder; },
        maybeSingle() { state.singleRow = true; return builder; },
        then(resolve, reject) {
            try {
                const list = dbState[table] || [];
                const applyFilters = () => list.filter((r) => state.filters.every((fn) => fn(r)));
                if (state.mode === 'insert') {
                    const row = {
                        id: state.payload.id || `88880000-0000-4000-8000-${String(list.length + 1).padStart(12, '0')}`,
                        created_at: new Date().toISOString(),
                        ...state.payload,
                    };
                    list.push(row);
                    return Promise.resolve({ data: state.singleRow ? { ...row } : [{ ...row }], error: null }).then(resolve, reject);
                }
                if (state.mode === 'update') {
                    if (table === 'patient_problem_requests' && flags.failProblemRequestUpdate) {
                        return Promise.resolve({ data: null, error: { message: 'Simulated DB update failure' } }).then(resolve, reject);
                    }
                    const matches = applyFilters();
                    for (const m of matches) Object.assign(m, state.payload);
                    const out = state.singleRow ? (matches[0] ? { ...matches[0] } : null) : matches.map((m) => ({ ...m }));
                    return Promise.resolve({ data: out, error: null }).then(resolve, reject);
                }
                if (state.mode === 'delete') {
                    const matches = applyFilters();
                    dbState[table] = list.filter((r) => !matches.includes(r));
                    return Promise.resolve({ data: matches, error: null }).then(resolve, reject);
                }
                const matched = applyFilters().map((r) => ({ ...r }));
                return Promise.resolve({ data: state.singleRow ? (matched[0] || null) : matched, error: null }).then(resolve, reject);
            } catch (err) {
                return Promise.reject(err).then(resolve, reject);
            }
        },
    };
    return builder;
}

supabaseConfig.supabaseAdmin = { from: (t) => makeQueryBuilder(t) };

const problemRequestController = require('../src/controllers/problemRequestController');
const { Referral } = require('../src/models/Schemas');

function mockRes() {
    return {
        statusCode: 200,
        body: null,
        status(c) { this.statusCode = c; return this; },
        json(b) { this.body = b; return this; },
    };
}

test('Phase 3: createProblemRequest persists specialty/district_id & routes to active COORDINATOR', async () => {
    resetState();
    const res = mockRes();
    await problemRequestController.createProblemRequest(
        {
            user: { id: IDS.patient, role: 'Patient', name: 'Anu Patient' },
            body: {
                problemCategory: 'Cardiology Consultation',
                problemDescription: 'Chest tightness',
                specialty: 'Cardiology',
                city: 'Hyderabad',
                escalationType: 'COORDINATOR_ASSISTANCE',
            },
        },
        res
    );
    assert.equal(res.statusCode, 201);
    assert.equal(res.body.success, true);
    assert.equal(res.body.assignedCoordinator?.id, IDS.coordinator);
    assert.equal(res.body.request.specialty, 'Cardiology');
    assert.equal(res.body.request.district, 'Hyderabad');
    assert.equal(res.body.request.district_id, IDS.districtHyd);
});

test('Phase 3: acceptProblemRequest propagates DB failure & scopes suggestions + history cleanly', async () => {
    resetState();
    flags.failProblemRequestUpdate = true;
    const failRes = mockRes();
    await problemRequestController.acceptProblemRequest(
        { params: { id: IDS.reqAccept }, body: { timeSlot: '11:00 AM' }, user: { id: IDS.doctorUserB, role: 'DOCTOR' } },
        failRes
    );
    assert.equal(failRes.statusCode, 500);
    assert.equal(failRes.body.success, false);

    flags.failProblemRequestUpdate = false;
    const okRes = mockRes();
    await problemRequestController.acceptProblemRequest(
        { params: { id: IDS.reqAccept }, body: { timeSlot: '11:00 AM', date: '2026-12-20' }, user: { id: IDS.doctorUserB, role: 'DOCTOR' } },
        okRes
    );
    assert.equal(okRes.statusCode, 200);
    assert.equal(okRes.body.success, true);
    assert.equal(dbState.dentist_suggestions.find((s) => s.id === 'sug-1').status, 'REASSIGNED');
    assert.equal(dbState.dentist_suggestions.find((s) => s.id === 'sug-2').status, 'ACCEPTED');
    assert.equal(dbState.patient_assignment_history.find((h) => h.id === 'pah-1').status, 'DENTIST_ACCEPTED');
    assert.match(okRes.body.request.admin_notes, /COORD_META:/);
    assert.match(okRes.body.request.admin_notes, /Confirmed Slot: 11:00 AM/);
});

test('Phase 3: declineProblemRequest scopes SUGGESTED rows & updates assignment history', async () => {
    resetState();
    const res = mockRes();
    await problemRequestController.declineProblemRequest(
        { params: { id: IDS.reqDecline }, body: { reason: 'Slot unavailable' }, user: { id: IDS.doctorUserB, role: 'DOCTOR', name: 'Dr. Sita' } },
        res
    );
    assert.equal(res.statusCode, 200);
    assert.equal(res.body.success, true);
    assert.equal(dbState.dentist_suggestions.find((s) => s.id === 'sug-3').status, 'REASSIGNED');
    assert.equal(dbState.dentist_suggestions.find((s) => s.id === 'sug-4').status, 'DECLINED');
    assert.equal(dbState.patient_assignment_history.find((h) => h.id === 'pah-2').status, 'DECLINED');
});

test('Phase 3: Referral.updateStatusForReferredUser matches using matchDoctorIds (users.id vs dentists.id)', async () => {
    resetState();
    const updated = await Referral.updateStatusForReferredUser(IDS.patient, 'CONSULTATION_BOOKED', {
        appointment_id: 'appt-999',
        assigned_doctor_id: IDS.doctorA,
        matchDoctorIds: [IDS.doctorA, IDS.doctorUserA],
    });
    assert.ok(updated);
    assert.equal(updated.status, 'CONSULTATION_BOOKED');
    assert.equal(updated.appointment_id, 'appt-999');
});
