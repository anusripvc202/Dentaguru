const test = require('node:test');
const assert = require('node:assert/strict');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_phase4_coordinator_notifications_secret';

const supabaseConfig = require('../src/config/supabase');

const IDS = {
    mainAdmin: '10100000-0000-4000-8000-000000000001',
    hydCoord: '10100000-0000-4000-8000-000000000002',
    wglCoord: '10100000-0000-4000-8000-000000000003',
    patientHyd: '20200000-0000-4000-8000-000000000001',
    doctorUser: '30300000-0000-4000-8000-000000000001',
    doctor: '40400000-0000-4000-8000-000000000001',
    distHyd: '50500000-0000-4000-8000-000000000001',
    distWgl: '50500000-0000-4000-8000-000000000002',
    probHyd: '60600000-0000-4000-8000-000000000001',
    notifBroadcastHyd: '70700000-0000-4000-8000-000000000001',
    notifBroadcastWgl: '70700000-0000-4000-8000-000000000002',
    notifCoordDirect: '70700000-0000-4000-8000-000000000003',
    notifDoctorOld: '70700000-0000-4000-8000-000000000004',
};

const dbState = {
    users: [
        { id: IDS.mainAdmin, name: 'Main Admin', role: 'ADMIN', status: 'ACTIVE' },
        { id: IDS.hydCoord, name: 'Hyd Coordinator', role: 'COORDINATOR', status: 'ACTIVE' },
        { id: IDS.wglCoord, name: 'Wgl Coordinator', role: 'SUB_ADMIN', status: 'ACTIVE' },
        { id: IDS.patientHyd, name: 'Ravi Hyd', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', district: 'Hyderabad', district_id: IDS.distHyd },
        { id: IDS.doctorUser, name: 'Dr. Anand', role: 'DOCTOR', status: 'ACTIVE' },
    ],
    districts: [
        { id: IDS.distHyd, name: 'Hyderabad', state: 'Telangana', legacy_id: 'dist-hyd', is_active: true },
        { id: IDS.distWgl, name: 'Warangal', state: 'Telangana', legacy_id: 'dist-warangal', is_active: true },
    ],
    sub_admin_districts: [
        { id: 'sd-h', sub_admin_user_id: IDS.hydCoord, district_id: IDS.distHyd, districts: { id: IDS.distHyd, name: 'Hyderabad', is_active: true } },
        { id: 'sd-w', sub_admin_user_id: IDS.wglCoord, district_id: IDS.distWgl, districts: { id: IDS.distWgl, name: 'Warangal', is_active: true } },
    ],
    dentists: [
        { id: IDS.doctor, user_id: IDS.doctorUser, speciality: 'Cardiology', verification_status: 'APPROVED', availability_status: 'Available', users: { id: IDS.doctorUser, name: 'Dr. Anand', status: 'ACTIVE' } },
    ],
    patient_problem_requests: [],
    notifications: [],
    notification_reads: [],
};

function resetState() {
    dbState.patient_problem_requests = [
        {
            id: IDS.probHyd,
            patient_id: IDS.patientHyd,
            patient_name: 'Ravi Hyd',
            city: 'Hyderabad',
            district: 'Hyderabad',
            district_id: IDS.distHyd,
            status: 'PENDING_ADMIN_REVIEW',
            suggested_dentist_id: null,
            admin_notes: 'Initial note',
        },
    ];
    dbState.notifications = [
        {
            id: IDS.notifBroadcastHyd,
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: 'Hyderabad Request',
            message: 'New request in Hyderabad district',
            read: false,
            created_at: '2026-12-16T10:00:00.000Z',
        },
        {
            id: IDS.notifBroadcastWgl,
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: 'Warangal Request',
            message: 'New request in Warangal district',
            read: false,
            created_at: '2026-12-16T10:01:00.000Z',
        },
        {
            id: IDS.notifCoordDirect,
            recipient_role: 'Coordinator',
            recipient_id: IDS.hydCoord,
            title: 'Direct Coord Alert',
            message: 'Assigned assistance call',
            read: false,
            created_at: '2026-12-16T10:02:00.000Z',
        },
        {
            id: IDS.notifDoctorOld,
            recipient_role: 'Dentist',
            recipient_id: IDS.doctor,
            title: 'Doctor Visit Alert',
            message: 'New consultation visit',
            read: false,
            created_at: '2026-12-16T08:00:00.000Z',
        },
    ];
    dbState.notification_reads = [];
}

function makeQueryBuilder(table) {
    const state = { mode: 'select', filters: [], payload: null, singleRow: false, sqlScopedArgs: [] };
    const builder = {
        select() { return builder; },
        insert(payload) { state.mode = 'insert'; state.payload = Array.isArray(payload) ? payload[0] : payload; return builder; },
        upsert(payload) { state.mode = 'upsert'; state.payload = Array.isArray(payload) ? payload : [payload]; return builder; },
        update(payload) { state.mode = 'update'; state.payload = payload; return builder; },
        eq(col, val) { state.filters.push((row) => String(row?.[col] ?? '') === String(val ?? '')); return builder; },
        in(col, vals) {
            state.sqlScopedArgs.push({ op: 'in', col, vals });
            const set = new Set((vals || []).map(String));
            state.filters.push((row) => set.has(String(row?.[col] ?? '')));
            return builder;
        },
        or(expr) {
            state.sqlScopedArgs.push({ op: 'or', expr });
            const parts = [];
            // Support col.in.(a,b,c) and col.eq.v
            const regex = /([a-zA-Z0-9_]+)\.(in|eq)\.(\([^)]*\)|[^,]+)/g;
            let m;
            while ((m = regex.exec(String(expr || ''))) !== null) {
                const [, col, op, rawVal] = m;
                if (op === 'in') {
                    const inner = rawVal.slice(1, -1).split(',').map((s) => s.trim());
                    parts.push((row) => inner.includes(String(row?.[col] ?? '')));
                } else {
                    parts.push((row) => String(row?.[col] ?? '') === String(rawVal));
                }
            }
            if (parts.length > 0) state.filters.push((row) => parts.some((fn) => fn(row)));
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
                    const row = { id: state.payload.id || `99990000-0000-4000-8000-${String(list.length + 1).padStart(12, '0')}`, created_at: new Date().toISOString(), ...state.payload };
                    list.push(row);
                    return Promise.resolve({ data: state.singleRow ? { ...row } : [{ ...row }], error: null }).then(resolve, reject);
                }
                if (state.mode === 'upsert') {
                    for (const row of state.payload) list.push(row);
                    return Promise.resolve({ data: state.payload, error: null }).then(resolve, reject);
                }
                if (state.mode === 'update') {
                    const matches = applyFilters();
                    for (const m of matches) Object.assign(m, state.payload);
                    return Promise.resolve({ data: state.singleRow ? (matches[0] ? { ...matches[0] } : null) : matches.map((m) => ({ ...m })), error: null }).then(resolve, reject);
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
const appointmentController = require('../src/controllers/appointmentController');
const { Notification } = require('../src/models/Schemas');

function mockRes() {
    return { statusCode: 200, body: null, status(c) { this.statusCode = c; return this; }, json(b) { this.body = b; return this; } };
}

test('Phase 4: updateCoordinatorStatus preserves problem status & blocks raw doctorId bypass', async () => {
    resetState();
    const bypassRes = mockRes();
    await problemRequestController.updateCoordinatorStatus(
        {
            params: { id: IDS.probHyd },
            body: { status: 'Doctor Identified', doctorId: IDS.doctor },
            user: { id: IDS.hydCoord, role: 'COORDINATOR', name: 'Hyd Coordinator' },
        },
        bypassRes
    );
    assert.equal(bypassRes.statusCode, 400);
    assert.equal(bypassRes.body.code, 'USE_ATOMIC_ASSIGN_ENDPOINT');
    assert.equal(dbState.patient_problem_requests[0].suggested_dentist_id, null);

    const okRes = mockRes();
    await problemRequestController.updateCoordinatorStatus(
        {
            params: { id: IDS.probHyd },
            body: { status: 'Contacting Patient', followUpNote: 'Called patient at 4 PM' },
            user: { id: IDS.hydCoord, role: 'COORDINATOR', name: 'Hyd Coordinator' },
        },
        okRes
    );
    assert.equal(okRes.statusCode, 200);
    assert.equal(okRes.body.success, true);
    assert.equal(okRes.body.coordinatorStatus, 'Contacting Patient');
    // Lifecycle status remains PENDING_ADMIN_REVIEW (not corrupted into CONTACTING_PATIENT!)
    assert.equal(dbState.patient_problem_requests[0].status, 'PENDING_ADMIN_REVIEW');
    assert.match(dbState.patient_problem_requests[0].admin_notes, /COORD_META:/);
});

test('Phase 4: Notifications enforce SQL scoping, Sub-Admin district isolation, and per-user broadcast reads', async () => {
    resetState();
    Notification._perUserBroadcastReads.clear();

    // Hyd Coordinator only sees Hyd broadcast + own direct alert (NEVER Warangal!)
    const hydRes = mockRes();
    await appointmentController.getNotifications(
        { user: { id: IDS.hydCoord, role: 'COORDINATOR' }, query: {} },
        hydRes
    );
    assert.equal(hydRes.statusCode, 200);
    const hydIds = hydRes.body.notifications.map((n) => n.id);
    assert.ok(hydIds.includes(IDS.notifBroadcastHyd));
    assert.ok(hydIds.includes(IDS.notifCoordDirect));
    assert.ok(!hydIds.includes(IDS.notifBroadcastWgl));

    // Marking all read as Hyd Coordinator does NOT mutate global ALL_ADMINS row for Main Admin
    const markRes = mockRes();
    await appointmentController.markAllNotificationsRead(
        { user: { id: IDS.hydCoord, role: 'COORDINATOR' }, body: {}, query: {} },
        markRes
    );
    assert.equal(markRes.statusCode, 200);

    // Main Admin still sees Hyderabad ALL_ADMINS broadcast unread while direct Hyd alert remained per-user!
    const adminRes = mockRes();
    await appointmentController.getNotifications(
        { user: { id: IDS.mainAdmin, role: 'ADMIN' }, query: {} },
        adminRes
    );
    const adminHydBroadcast = adminRes.body.notifications.find((n) => n.id === IDS.notifBroadcastHyd);
    assert.equal(adminHydBroadcast.read, false);

    // Doctor lookup via users.id resolves dentists.id cleanly
    const docRes = mockRes();
    await appointmentController.getNotifications(
        { user: { id: IDS.doctorUser, role: 'DOCTOR' }, query: {} },
        docRes
    );
    assert.equal(docRes.statusCode, 200);
    assert.ok(docRes.body.notifications.some((n) => n.id === IDS.notifDoctorOld));
});
