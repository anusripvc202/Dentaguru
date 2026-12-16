const test = require('node:test');
const assert = require('node:assert/strict');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_phase2_appointments_consultations_secret';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    patientUser: '10000000-0000-4000-8000-000000000001',
    doctorUser: '20000000-0000-4000-8000-000000000001',
    doctor: '30000000-0000-4000-8000-000000000001',
    clinic: '40000000-0000-4000-8000-000000000001',
    request: '50000000-0000-4000-8000-000000000001',
    appt1: '60000000-0000-4000-8000-000000000001',
    apptCompleted: '60000000-0000-4000-8000-000000000002',
    apptCancelled: '60000000-0000-4000-8000-000000000003',
    apptNoShow: '60000000-0000-4000-8000-000000000004',
};

const dbState = {
    users: [
        { id: IDS.patientUser, name: 'Anu Patient', role: 'Patient', status: 'ACTIVE', phone: '9000030001' },
        { id: IDS.doctorUser, name: 'Dr. Ravi Kumar', role: 'DOCTOR', status: 'ACTIVE', phone: '9000030002' },
    ],
    dentists: [
        {
            id: IDS.doctor,
            user_id: IDS.doctorUser,
            clinic_id: IDS.clinic,
            speciality: 'General Dentistry',
            verification_status: 'APPROVED',
            availability_status: 'Available',
            users: { id: IDS.doctorUser, name: 'Dr. Ravi Kumar', status: 'ACTIVE', phone: '9000030002' },
            clinics: { id: IDS.clinic, clinic_name: 'City Care', location: 'Hyderabad' },
        },
    ],
    clinics: [{ id: IDS.clinic, clinic_name: 'City Care', location: 'Hyderabad', status: 'APPROVED' }],
    appointments: [],
    appointment_status_history: [],
    medical_records: [],
    notifications: [],
};

function resetAppointments() {
    const tomorrow = new Date(Date.now() + 2 * 86400000).toISOString().split('T')[0];
    dbState.appointments = [
        {
            id: IDS.appt1,
            patient_id: IDS.patientUser,
            dentist_id: IDS.doctor,
            clinic_id: IDS.clinic,
            request_id: IDS.request,
            date: `${tomorrow}T00:00:00.000Z`,
            appointment_date: tomorrow,
            time_slot: '10:00 AM',
            treatment: 'In-Person - Consultation',
            consultation_type: 'In-Person',
            status: 'PENDING',
            qr_code_string: 'DENTAGURU-INIT-1',
        },
        {
            id: IDS.apptCompleted,
            patient_id: IDS.patientUser,
            dentist_id: IDS.doctor,
            clinic_id: IDS.clinic,
            date: `${tomorrow}T00:00:00.000Z`,
            appointment_date: tomorrow,
            time_slot: '11:00 AM',
            treatment: 'Consultation',
            status: 'COMPLETED',
            qr_code_string: 'DENTAGURU-DONE-2',
        },
        {
            id: IDS.apptCancelled,
            patient_id: IDS.patientUser,
            dentist_id: IDS.doctor,
            clinic_id: IDS.clinic,
            date: `${tomorrow}T00:00:00.000Z`,
            appointment_date: tomorrow,
            time_slot: '12:00 PM',
            treatment: 'Consultation',
            status: 'CANCELLED',
            qr_code_string: 'DENTAGURU-CANC-3',
        },
        {
            id: IDS.apptNoShow,
            patient_id: IDS.patientUser,
            dentist_id: IDS.doctor,
            clinic_id: IDS.clinic,
            date: `${tomorrow}T00:00:00.000Z`,
            appointment_date: tomorrow,
            time_slot: '02:00 PM',
            treatment: 'Consultation',
            status: 'PENDING',
            qr_code_string: 'DENTAGURU-NS-4',
        },
    ];
    dbState.appointment_status_history = [];
    dbState.medical_records = [];
    dbState.notifications = [];
}

function makeQueryBuilder(table) {
    const state = {
        mode: 'select',
        filters: [],
        payload: null,
        singleRow: false,
    };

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
        delete() {
            state.mode = 'delete';
            return builder;
        },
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
                if (!m) return false;
                return String(row?.[m[1]] ?? '') === String(m[2]);
            }));
            return builder;
        },
        order() { return builder; },
        limit() { return builder; },
        single() {
            state.singleRow = true;
            return builder;
        },
        maybeSingle() {
            state.singleRow = true;
            return builder;
        },
        then(resolve, reject) {
            try {
                const list = dbState[table] || [];
                const applyFilters = () => list.filter((r) => state.filters.every((fn) => fn(r)));

                if (state.mode === 'insert') {
                    const row = {
                        id: state.payload.id || `90000000-0000-4000-8000-${String(list.length + 1).padStart(12, '0')}`,
                        created_at: new Date().toISOString(),
                        ...state.payload,
                    };
                    list.push(row);
                    return Promise.resolve({ data: state.singleRow ? row : [row], error: null }).then(resolve, reject);
                }
                if (state.mode === 'update') {
                    const matches = applyFilters();
                    for (const m of matches) Object.assign(m, state.payload);
                    const out = state.singleRow ? (matches[0] || null) : matches;
                    return Promise.resolve({ data: out, error: null }).then(resolve, reject);
                }
                if (state.mode === 'delete') {
                    const matches = applyFilters();
                    const remaining = list.filter((r) => !matches.includes(r));
                    dbState[table] = remaining;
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

supabaseConfig.supabaseAdmin = {
    from(table) {
        return makeQueryBuilder(table);
    },
    async rpc() {
        return { data: null, error: { message: 'rpc disabled in unit test' } };
    },
};

const { AppointmentSlotLock, DoctorAvailability } = require('../src/models/Schemas');
const appointmentController = require('../src/controllers/appointmentController');

function mockRes() {
    const res = {
        statusCode: 200,
        body: null,
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
    return res;
}

test('Phase 2: AppointmentSlotLock.confirmBooking forwards requestId into created appointment', async () => {
    resetAppointments();
    AppointmentSlotLock._clearInMemory();
    DoctorAvailability.resolveCanonicalIds = async () => ({
        canonicalId: IDS.doctor,
        dentistTableId: IDS.doctor,
        userTableId: IDS.doctorUser,
        idsToMatch: [IDS.doctor, IDS.doctorUser],
        allIds: [IDS.doctor, IDS.doctorUser],
    });
    const tomorrow = new Date(Date.now() + 2 * 86400000).toISOString().split('T')[0];
    const lock = await AppointmentSlotLock.acquire({
        dentistId: IDS.doctor,
        patientId: IDS.patientUser,
        date: tomorrow,
        startTime: '03:00 PM',
        endTime: '03:30 PM',
        startMin: 15 * 60,
        endMin: 15 * 60 + 30,
        consultationType: 'In-Person',
    });
    assert.equal(lock.success, true);

    const confirmed = await AppointmentSlotLock.confirmBooking({
        patientId: IDS.patientUser,
        dentistId: IDS.doctor,
        clinicId: IDS.clinic,
        requestId: IDS.request,
        date: tomorrow,
        timeSlot: '03:00 PM',
        startMin: 15 * 60,
        durationMinutes: 20,
        bufferMinutes: 10,
        consultationType: 'In-Person',
        treatment: 'In-Person - Checkup',
        status: 'PENDING',
        lockId: lock.lockId,
    });
    assert.equal(confirmed.success, true);
    assert.equal(confirmed.appointment.request_id, IDS.request);
});

test('Phase 2: appointment lifecycle logs history & blocks finalized transitions cleanly', async () => {
    resetAppointments();
    const docUser = { id: IDS.doctorUser, role: 'DOCTOR', name: 'Dr. Ravi Kumar' };

    // Finalized completed appointment cannot be accepted, started, delayed, cancelled, or marked no-show
    for (const [fnName, expectedFragment] of [
        ['acceptAppointment', 'already been marked as completed'],
        ['startConsultation', 'already been marked as completed'],
        ['markConsultationDelayed', 'already been marked as completed'],
        ['markPatientNoShow', 'already been marked as completed'],
        ['cancelAppointment', 'already been marked as completed'],
    ]) {
        const res = mockRes();
        await appointmentController[fnName](
            { params: { id: IDS.apptCompleted }, body: {}, user: docUser },
            res
        );
        assert.equal(res.statusCode, 409, `${fnName} must return 409 for COMPLETED`);
        assert.equal(res.body.code, 'APPOINTMENT_ALREADY_COMPLETED');
        assert.match(res.body.message, new RegExp(expectedFragment, 'i'));
    }

    // Cancelled appointment returns APPOINTMENT_FINALIZED with action-specific message (not completed message)
    const delayCancelRes = mockRes();
    await appointmentController.markConsultationDelayed(
        { params: { id: IDS.apptCancelled }, body: { delayMinutes: 15 }, user: docUser },
        delayCancelRes
    );
    assert.equal(delayCancelRes.statusCode, 409);
    assert.equal(delayCancelRes.body.code, 'APPOINTMENT_FINALIZED');
    assert.match(delayCancelRes.body.message, /mark consultation delayed/i);

    // PENDING -> CONFIRMED -> DELAYED -> IN_PROGRESS -> COMPLETED logs status history and returns formatted record
    const acceptRes = mockRes();
    await appointmentController.acceptAppointment({ params: { id: IDS.appt1 }, body: {}, user: docUser }, acceptRes);
    assert.equal(acceptRes.statusCode, 200);
    assert.equal(acceptRes.body.success, true);

    const delayRes = mockRes();
    await appointmentController.markConsultationDelayed(
        { params: { id: IDS.appt1 }, body: { delayMinutes: 15 }, user: docUser },
        delayRes
    );
    assert.equal(delayRes.statusCode, 200);
    assert.equal(delayRes.body.success, true);

    const completeRes = mockRes();
    await appointmentController.completeConsultation(
        {
            params: { id: IDS.appt1 },
            body: { diagnosis: 'Gingivitis', prescriptions: [{ name: 'Paracetamol' }] },
            user: docUser,
        },
        completeRes
    );
    assert.equal(completeRes.statusCode, 200);
    assert.equal(completeRes.body.success, true);
    assert.equal(completeRes.body.record.patientId, IDS.patientUser);
    assert.equal(completeRes.body.record.appointmentId, IDS.appt1);
    assert.equal(completeRes.body.record.recordSource, 'doctor_issued');

    const transitions = dbState.appointment_status_history.map((h) => `${h.previous_status}->${h.new_status}`);
    assert.ok(transitions.includes('PENDING->CONFIRMED'));
    assert.ok(transitions.includes('CONFIRMED->DELAYED'));
    assert.ok(transitions.includes('DELAYED->COMPLETED'));

    // PENDING -> NO_SHOW succeeds cleanly (no longer falsely blocked by completeConsultation's guard!)
    const noShowRes = mockRes();
    await appointmentController.markPatientNoShow({ params: { id: IDS.apptNoShow }, body: {}, user: docUser }, noShowRes);
    assert.equal(noShowRes.statusCode, 200);
    assert.equal(noShowRes.body.success, true);
});
