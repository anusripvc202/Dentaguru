const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://example.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-pat-fixes';
process.env.REFRESH_SECRET = process.env.REFRESH_SECRET || 'test-refresh-secret-pat-fixes';

function makeRes() {
    return {
        statusCode: 200,
        body: null,
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
}

test('Patient Dashboard: getAppointments scope filtering, cancel guards, and Edge Core parity', async (t) => {
    const schemasPath = require.resolve('../src/models/Schemas');
    const bookingCfgPath = require.resolve('../src/config/bookingRulesConfig');
    const apptCtrlPath = require.resolve('../src/controllers/appointmentController');

    const saved = new Map();
    for (const p of [schemasPath, bookingCfgPath, apptCtrlPath]) saved.set(p, require.cache[p]);

    const today = new Date();
    const yesterday = new Date(today.getTime() - 86400000);
    const tomorrow = new Date(today.getTime() + 86400000);
    const ymd = (d) => d.toISOString().split('T')[0];

    const appointmentsDb = [
        { id: 'a-future-confirmed', patient_id: 'pat-1', dentist_id: 'doc-1', status: 'CONFIRMED', appointment_date: ymd(tomorrow), time_slot: '10:30 AM' },
        { id: 'a-past-pending', patient_id: 'pat-1', dentist_id: 'doc-1', status: 'PENDING', appointment_date: ymd(yesterday), time_slot: '09:00 AM' },
        { id: 'a-completed', patient_id: 'pat-1', dentist_id: 'doc-1', status: 'COMPLETED', appointment_date: ymd(tomorrow), time_slot: '11:00 AM' },
        { id: 'a-cancelled', patient_id: 'pat-1', dentist_id: 'doc-1', status: 'CANCELLED', appointment_date: ymd(tomorrow), time_slot: '02:00 PM' },
        { id: 'a-other-patient', patient_id: 'pat-2', dentist_id: 'doc-1', status: 'CONFIRMED', appointment_date: ymd(tomorrow), time_slot: '03:00 PM' },
    ];

    require.cache[schemasPath] = {
        id: schemasPath,
        filename: schemasPath,
        loaded: true,
        exports: {
            Appointment: {
                async find(q = {}) {
                    const filterPid = q.patient_id || q.patientId;
                    if (!filterPid) return appointmentsDb;
                    if (typeof filterPid === 'object' && Array.isArray(filterPid.$in)) {
                        return appointmentsDb.filter((a) => filterPid.$in.includes(a.patient_id));
                    }
                    return appointmentsDb.filter((a) => a.patient_id === filterPid);
                },
                async findById(id) {
                    return appointmentsDb.find((a) => a.id === id) || null;
                },
                async findByIdAndUpdate(id, patch) {
                    const row = appointmentsDb.find((a) => a.id === id);
                    if (row) Object.assign(row, patch);
                    return row;
                },
            },
            Referral: { async find() { return []; } },
            Dentist: { async findById() { return null; } },
            Clinic: { async findById() { return null; } },
            User: { async findById(id) { return { id, name: 'Test User', role: 'Patient', status: 'ACTIVE' }; } },
            Notification: { async create() { return {}; } },
            AppointmentStatusHistory: { async logTransition() { return {}; } },
            PatientAssignmentHistory: {},
            District: { resolveDistrictFromLocation: () => ({}), ensureHydrated: async () => {} },
            SubAdminDistrict: { canSubAdminAccessPatientSync: () => ({ allowed: false }) },
            PatientProblemRequest: {},
            resolveUserUuid: async (id) => id,
            resolveDentistIds: async () => ({ allIds: [] }),
        },
    };

    delete require.cache[apptCtrlPath];
    const apptCtrl = require(apptCtrlPath);

    t.after(() => {
        for (const [p, entry] of saved.entries()) {
            if (entry) require.cache[p] = entry;
            else delete require.cache[p];
        }
    });

    const pat1 = { id: 'pat-1', role: 'Patient', status: 'ACTIVE' };

    await t.test('1. scope=upcoming returns ONLY future non-cancelled non-completed visits for caller', async () => {
        const res = makeRes();
        await apptCtrl.getAppointments({ user: pat1, query: { scope: 'upcoming' } }, res);
        assert.equal(res.statusCode, 200);
        const ids = res.body.appointments.map((a) => a.id);
        assert.deepEqual(ids, ['a-future-confirmed']);
    });

    await t.test('2. scope=past includes completed AND past active visits (excludes cancelled & future)', async () => {
        const res = makeRes();
        await apptCtrl.getAppointments({ user: pat1, query: { scope: 'past' } }, res);
        assert.equal(res.statusCode, 200);
        const ids = res.body.appointments.map((a) => a.id).sort();
        assert.deepEqual(ids, ['a-completed', 'a-past-pending']);
    });

    await t.test('3. scope=cancelled returns only cancelled/rejected visits', async () => {
        const res = makeRes();
        await apptCtrl.getAppointments({ user: pat1, query: { scope: 'cancelled' } }, res);
        assert.equal(res.statusCode, 200);
        const ids = res.body.appointments.map((a) => a.id);
        assert.deepEqual(ids, ['a-cancelled']);
    });

    await t.test('4. Patient cannot cancel completed, already-cancelled, or another patient visit', async () => {
        const completedRes = makeRes();
        await apptCtrl.cancelAppointment({ user: pat1, params: { id: 'a-completed' }, body: {} }, completedRes);
        assert.equal(completedRes.statusCode, 409);

        const cancelledRes = makeRes();
        await apptCtrl.cancelAppointment({ user: pat1, params: { id: 'a-cancelled' }, body: {} }, cancelledRes);
        assert.equal(cancelledRes.statusCode, 409);

        const otherRes = makeRes();
        await apptCtrl.cancelAppointment({ user: pat1, params: { id: 'a-other-patient' }, body: {} }, otherRes);
        assert.equal(otherRes.statusCode, 403);
    });

    await t.test('5. Patient can cancel eligible upcoming appointment', async () => {
        const res = makeRes();
        await apptCtrl.cancelAppointment({ user: pat1, params: { id: 'a-future-confirmed' }, body: {} }, res);
        assert.equal(res.statusCode, 200);
        assert.equal(res.body.success, true);
        assert.equal(appointmentsDb.find((a) => a.id === 'a-future-confirmed').status, 'CANCELLED');
    });

    await t.test('6. Edge Core synced appointmentController includes scopeFilter', () => {
        const root = path.resolve(__dirname, '../..');
        const edgeSrc = fs.readFileSync(path.join(root, 'supabase/functions/_shared/core/controllers/appointmentController.js'), 'utf8');
        assert.ok(edgeSrc.includes('scopeFilter'));
    });
});
