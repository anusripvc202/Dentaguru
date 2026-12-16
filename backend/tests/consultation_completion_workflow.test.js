const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_consult_complete_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    adminUser: '11111111-1111-4111-8111-111111111001',
    docUser: '22222222-2222-4222-8222-222222222001',
    dentist: '33333333-3333-4333-8333-333333333001',
    clinic: '44444444-4444-4444-8444-444444444001',
    patCompleted: '55555555-5555-4555-8555-555555555001',
    patAssignedAfterComplete: '55555555-5555-4555-8555-555555555002',
    patPendingAfterComplete: '55555555-5555-4555-8555-555555555003',
    apptConfirmed: '66666666-6666-4666-8666-666666666001',
    apptInProgress: '66666666-6666-4666-8666-666666666002',
    apptDelayed: '66666666-6666-4666-8666-666666666003',
    apptCancelled: '66666666-6666-4666-8666-666666666004',
    apptRejected: '66666666-6666-4666-8666-666666666005',
    apptPending: '66666666-6666-4666-8666-666666666006',
    apptOldCompleted: '66666666-6666-4666-8666-666666666007',
    apptOngoingAfterComplete: '66666666-6666-4666-8666-666666666008',
};

const dbState = {
    users: [
        { id: IDS.adminUser, name: 'Main Admin', email: 'admin@gshealth.test', phone: '9000000001', role: 'Admin', status: 'ACTIVE' },
        { id: IDS.docUser, name: 'Dr. Kavitha Rao', email: 'kavitha@gshealth.test', phone: '9000000002', role: 'Dentist', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.patCompleted, name: 'Ravi Completed', email: 'ravi@gshealth.test', phone: '9876500001', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034', created_at: '2026-12-10T09:00:00.000Z' },
        { id: IDS.patAssignedAfterComplete, name: 'Meera Reassigned', email: 'meera@gshealth.test', phone: '9876500002', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034', created_at: '2026-12-10T09:00:00.000Z' },
        { id: IDS.patPendingAfterComplete, name: 'Arjun Ongoing', email: 'arjun@gshealth.test', phone: '9876500003', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034', created_at: '2026-12-10T09:00:00.000Z' },
    ],
    dentists: [
        {
            id: IDS.dentist,
            user_id: IDS.docUser,
            clinic_id: IDS.clinic,
            name: 'Dr. Kavitha Rao',
            speciality: 'Cardiology',
            specialty: 'Cardiology',
            availability_status: 'Available',
            is_available: true,
            verification_status: 'APPROVED',
            city: 'Hyderabad',
        },
    ],
    clinics: [
        { id: IDS.clinic, clinic_name: 'GS Heart Clinic', location: 'Banjara Hills', city: 'Hyderabad', pincode: '500034', phone: '9000111222', verification_status: 'APPROVED' },
    ],
    appointments: [
        { id: IDS.apptConfirmed, patient_id: IDS.patCompleted, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-16', time_slot: '10:00 AM', treatment: 'Cardiac Evaluation', status: 'CONFIRMED', created_at: '2026-12-15T09:00:00.000Z' },
        { id: IDS.apptInProgress, patient_id: IDS.patCompleted, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-16', time_slot: '11:00 AM', treatment: 'Follow-up ECG', status: 'IN_PROGRESS', created_at: '2026-12-15T10:00:00.000Z' },
        { id: IDS.apptDelayed, patient_id: IDS.patCompleted, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-16', time_slot: '12:00 PM', treatment: 'Echo Review', status: 'DELAYED', created_at: '2026-12-15T11:00:00.000Z' },
        { id: IDS.apptCancelled, patient_id: IDS.patCompleted, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-16', time_slot: '01:00 PM', treatment: 'Cancelled Visit', status: 'CANCELLED', created_at: '2026-12-15T12:00:00.000Z' },
        { id: IDS.apptRejected, patient_id: IDS.patCompleted, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-16', time_slot: '02:00 PM', treatment: 'Rejected Visit', status: 'REJECTED', created_at: '2026-12-15T13:00:00.000Z' },
        { id: IDS.apptPending, patient_id: IDS.patCompleted, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-16', time_slot: '03:00 PM', treatment: 'Unconfirmed Visit', status: 'PENDING', created_at: '2026-12-15T14:00:00.000Z' },
        { id: IDS.apptOldCompleted, patient_id: IDS.patAssignedAfterComplete, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-01', time_slot: '10:00 AM', treatment: 'Earlier Checkup', status: 'COMPLETED', actual_end_at: '2026-12-01T05:00:00.000Z', created_at: '2026-12-01T04:00:00.000Z' },
        { id: IDS.apptOngoingAfterComplete, patient_id: IDS.patPendingAfterComplete, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-17', time_slot: '09:30 AM', treatment: 'Ongoing Treatment', status: 'CONFIRMED', created_at: '2026-12-16T08:00:00.000Z' },
        { id: '66666666-6666-4666-8666-666666666009', patient_id: IDS.patPendingAfterComplete, dentist_id: IDS.dentist, clinic_id: IDS.clinic, date: '2026-12-02', time_slot: '09:30 AM', treatment: 'Past Completed Visit', status: 'COMPLETED', actual_end_at: '2026-12-02T04:30:00.000Z', created_at: '2026-12-02T04:00:00.000Z' },
    ],
    patient_problem_requests: [
        { id: '77777777-7777-4777-8777-777777777001', patient_id: IDS.patAssignedAfterComplete, patient_name: 'Meera Reassigned', suggested_dentist_id: IDS.dentist, problem_category: 'Cardiology', status: 'DENTIST_ACCEPTED', created_at: '2026-12-16T06:00:00.000Z' },
    ],
    patient_assignment_history: [],
    dentist_suggestions: [],
    medical_records: [],
    referrals: [],
    notifications: [],
    appointment_status_history: [],
    doctor_availability: [],
    doctor_blocked_slots: [],
    released_slots: [],
    districts: [],
    sub_admin_districts: [],
    patient_doctors: [],
    patient_clinics: [],
};

function enrichRow(table, row) {
    const copy = { ...row };
    if (table === 'appointments') {
        copy.patient = dbState.users.find((u) => u.id === row.patient_id) || null;
        const d = dbState.dentists.find((x) => x.id === row.dentist_id) || null;
        if (d) {
            copy.dentist = {
                ...d,
                users: dbState.users.find((u) => u.id === d.user_id) || null,
                clinics: dbState.clinics.find((c) => c.id === d.clinic_id) || null,
            };
        }
        copy.clinic = dbState.clinics.find((c) => c.id === row.clinic_id) || null;
    }
    if (table === 'dentists') {
        copy.users = dbState.users.find((u) => u.id === row.user_id) || null;
        copy.clinics = dbState.clinics.find((c) => c.id === row.clinic_id) || null;
    }
    return copy;
}

function makeQueryBuilder(table) {
    const filters = [];
    let pendingInsert = null;
    let pendingUpdate = null;
    let maxRows = null;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'neq') return String(row[f.col] ?? '') !== String(f.val ?? '');
        if (f.type === 'in') return f.vals.map(String).includes(String(row[f.col] ?? ''));
        if (f.type === 'ilike') {
            const needle = String(f.val ?? '').replace(/%/g, '').toLowerCase();
            return String(row[f.col] ?? '').toLowerCase().includes(needle);
        }
        if (f.type === 'or') {
            return f.expr.split(',').some((clause) => {
                const m = clause.trim().match(/^(\w+)\.(eq|ilike)\.(.+)$/);
                if (!m) return false;
                if (m[2] === 'ilike') return String(row[m[1]] ?? '').toLowerCase() === m[3].toLowerCase();
                return String(row[m[1]] ?? '') === m[3];
            });
        }
        return true;
    });

    const execute = async (singleMode = null) => {
        if (!dbState[table]) dbState[table] = [];
        const list = dbState[table];
        if (pendingInsert) {
            const items = Array.isArray(pendingInsert) ? pendingInsert : [pendingInsert];
            const inserted = items.map((item, idx) => {
                const row = {
                    id: item.id || `${table}-${list.length + idx + 1}`,
                    created_at: new Date().toISOString(),
                    updated_at: new Date().toISOString(),
                    ...item,
                };
                list.push(row);
                return enrichRow(table, row);
            });
            return { data: singleMode ? (inserted[0] || null) : inserted, error: null };
        }
        if (pendingUpdate) {
            const updated = [];
            for (const row of list) {
                if (matches(row)) {
                    Object.assign(row, pendingUpdate, { updated_at: new Date().toISOString() });
                    updated.push(enrichRow(table, row));
                }
            }
            return { data: singleMode ? (updated[0] || null) : updated, error: null };
        }
        let result = list.filter(matches).map((r) => enrichRow(table, r));
        if (maxRows != null) result = result.slice(0, maxRows);
        return { data: singleMode ? (result[0] || null) : result, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(col, val) { filters.push({ type: 'eq', col, val }); return builder; },
        neq(col, val) { filters.push({ type: 'neq', col, val }); return builder; },
        in(col, vals) { filters.push({ type: 'in', col, vals: Array.isArray(vals) ? vals : [vals] }); return builder; },
        ilike(col, val) { filters.push({ type: 'ilike', col, val }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        gte() { return builder; },
        lte() { return builder; },
        order() { return builder; },
        limit(n) { maxRows = n; return builder; },
        insert(payload) { pendingInsert = payload; return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        delete() { return builder; },
        maybeSingle() { return execute('maybeSingle'); },
        single() { return execute('single'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

const origFrom = supabaseConfig.supabaseAdmin.from.bind(supabaseConfig.supabaseAdmin);
const origGetUser = supabaseConfig.supabase.auth.getUser.bind(supabaseConfig.supabase.auth);
supabaseConfig.supabaseAdmin.from = (table) => makeQueryBuilder(table);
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
                res.on('data', (c) => { raw += c; });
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

test('Consultation completion validates status transitions, persists timestamp & doctor notifications, and reflects truthfully in Admin Directory & Track', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        const docToken = makeToken(dbState.users[1]);
        const adminToken = makeToken(dbState.users[0]);

        // 1. CONFIRMED -> COMPLETED
        const resConfirmed = await requestJson(server, {
            method: 'PATCH',
            path: `/api/v1/appointments/${IDS.apptConfirmed}/complete`,
            token: docToken,
            body: {},
        });
        assert.equal(resConfirmed.status, 200, JSON.stringify(resConfirmed.body));
        assert.equal(resConfirmed.body.success, true);
        assert.equal(resConfirmed.body.appointment.status, 'COMPLETED');
        assert.ok(resConfirmed.body.appointment.actual_end_at);

        // 2. IN_PROGRESS -> COMPLETED
        const resInProgress = await requestJson(server, {
            method: 'PATCH',
            path: `/api/v1/appointments/${IDS.apptInProgress}/complete`,
            token: docToken,
            body: {},
        });
        assert.equal(resInProgress.status, 200);
        assert.equal(resInProgress.body.appointment.status, 'COMPLETED');

        // 3. DELAYED -> COMPLETED
        const resDelayed = await requestJson(server, {
            method: 'PATCH',
            path: `/api/v1/appointments/${IDS.apptDelayed}/complete`,
            token: docToken,
            body: {},
        });
        assert.equal(resDelayed.status, 200);
        assert.equal(resDelayed.body.appointment.status, 'COMPLETED');

        // 4. Duplicate completion on already COMPLETED -> 409 APPOINTMENT_ALREADY_COMPLETED
        const resDup = await requestJson(server, {
            method: 'PATCH',
            path: `/api/v1/appointments/${IDS.apptConfirmed}/complete`,
            token: docToken,
            body: {},
        });
        assert.equal(resDup.status, 409);
        assert.equal(resDup.body.code, 'APPOINTMENT_ALREADY_COMPLETED');

        // 5. CANCELLED, REJECTED, and PENDING cannot be completed -> 409
        const resCancelled = await requestJson(server, {
            method: 'PATCH',
            path: `/api/v1/appointments/${IDS.apptCancelled}/complete`,
            token: docToken,
            body: {},
        });
        assert.equal(resCancelled.status, 409);
        assert.equal(resCancelled.body.code, 'APPOINTMENT_FINALIZED');

        const resRejected = await requestJson(server, {
            method: 'PATCH',
            path: `/api/v1/appointments/${IDS.apptRejected}/complete`,
            token: docToken,
            body: {},
        });
        assert.equal(resRejected.status, 409);
        assert.equal(resRejected.body.code, 'APPOINTMENT_FINALIZED');

        const resPending = await requestJson(server, {
            method: 'PATCH',
            path: `/api/v1/appointments/${IDS.apptPending}/complete`,
            token: docToken,
            body: {},
        });
        assert.equal(resPending.status, 409);
        assert.equal(resPending.body.code, 'INVALID_STATUS_TRANSITION');

        // 6. Verify Patient & Doctor notifications + status transition history created
        const patientNotif = dbState.notifications.find(
            (n) => n.recipient_role === 'Patient' && n.recipient_id === IDS.patCompleted && n.type === 'consultation_completed'
        );
        const doctorNotif = dbState.notifications.find(
            (n) => n.recipient_role === 'Dentist' && n.recipient_id === IDS.docUser && n.type === 'doctor_consultation_completed'
        );
        assert.ok(patientNotif, 'Patient completion notification must be created');
        assert.ok(doctorNotif, 'Doctor completion notification must be created');
        assert.ok(
            dbState.appointment_status_history.some((h) => h.appointment_id === IDS.apptConfirmed && h.new_status === 'COMPLETED'),
            'Status transition history must record COMPLETED'
        );

        // 7. Admin Patients Directory status priority check:
        //    - patCompleted -> 'Completed'
        //    - patAssignedAfterComplete (older COMPLETED appt + newer DENTIST_ACCEPTED request) -> 'Assigned'
        //    - patPendingAfterComplete (older COMPLETED appt + CONFIRMED appointment) -> 'In Treatment'
        //    Wait: first complete patCompleted's pending appt only? No, patCompleted still has apptPending (PENDING)!
        //    So mark apptPending cancelled to verify pure Completed, AND verify patAssignedAfterComplete & patPendingAfterComplete!
        const patCompletedPendingRow = dbState.appointments.find((a) => a.id === IDS.apptPending);
        patCompletedPendingRow.status = 'CANCELLED';

        const dirRes = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/admin/patients',
            token: adminToken,
        });
        assert.equal(dirRes.status, 200, JSON.stringify(dirRes.body));
        const pComp = dirRes.body.patients.find((p) => p.id === IDS.patCompleted);
        const pAssign = dirRes.body.patients.find((p) => p.id === IDS.patAssignedAfterComplete);
        const pOngoing = dirRes.body.patients.find((p) => p.id === IDS.patPendingAfterComplete);

        assert.equal(pComp.status, 'Completed');
        assert.equal(pAssign.status, 'Assigned', 'Active DENTIST_ACCEPTED request must not be hidden by older completed appointment');
        assert.equal(pOngoing.status, 'In Treatment', 'Active CONFIRMED appointment must outrank older completed appointment');

        // 8. Admin Track endpoint shows completed appointment, completion timestamp, doctor details & CONSULTATION_COMPLETED timeline event
        const trackRes = await requestJson(server, {
            method: 'GET',
            path: `/api/v1/admin/patients/${IDS.patCompleted}/tracking`,
            token: adminToken,
        });
        assert.equal(trackRes.status, 200, JSON.stringify(trackRes.body));
        assert.equal(trackRes.body.overview.status, 'Completed');
        const trackedAppt = trackRes.body.appointments.find((a) => a.id === IDS.apptConfirmed);
        assert.ok(trackedAppt);
        assert.equal(trackedAppt.status, 'COMPLETED');
        assert.equal(trackedAppt.isCompleted, true);
        assert.ok(trackedAppt.actualEndAt);
        assert.equal(trackedAppt.doctorName, 'Dr. Kavitha Rao');
        assert.ok(
            trackRes.body.timeline.some((t) => t.type === 'CONSULTATION_COMPLETED'),
            'Track timeline must contain CONSULTATION_COMPLETED event'
        );
    } finally {
        supabaseConfig.supabaseAdmin.from = origFrom;
        supabaseConfig.supabase.auth.getUser = origGetUser;
        await new Promise((resolve) => server.close(resolve));
    }
});
