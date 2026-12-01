const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_clinic_refer_patient_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    clinicAUser: '10000000-0000-4000-8000-000000000001',
    clinicA: '20000000-0000-4000-8000-000000000001',
    clinicBUser: '10000000-0000-4000-8000-000000000002',
    clinicB: '20000000-0000-4000-8000-000000000002',
    clinicDeletedUser: '10000000-0000-4000-8000-000000000003',
    clinicDeleted: '20000000-0000-4000-8000-000000000003',
    clinicInactiveUser: '10000000-0000-4000-8000-000000000004',
    clinicInactive: '20000000-0000-4000-8000-000000000004',

    docActiveUser: '30000000-0000-4000-8000-000000000001',
    docActive: '40000000-0000-4000-8000-000000000001',
    docDeletedUser: '30000000-0000-4000-8000-000000000002',
    docDeleted: '40000000-0000-4000-8000-000000000002',
    docClinicAUser: '30000000-0000-4000-8000-000000000003',
    docClinicA: '40000000-0000-4000-8000-000000000003',

    patClinicA1: '50000000-0000-4000-8000-000000000001',
    patClinicA2: '50000000-0000-4000-8000-000000000002',
    patClinicADeleted: '50000000-0000-4000-8000-000000000003',
    patClinicB1: '50000000-0000-4000-8000-000000000004',
};

const dbState = {
    users: [
        { id: IDS.clinicAUser, name: 'Sunrise Multispeciality Clinic', email: 'clinicA@gshealth.test', phone: '9000010001', role: 'CLINIC', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034' },
        { id: IDS.clinicBUser, name: 'Apollo Heart Hospital', email: 'clinicB@gshealth.test', phone: '9000010002', role: 'CLINIC', status: 'ACTIVE', city: 'Hyderabad', pincode: '500081' },
        { id: IDS.clinicDeletedUser, name: 'Closed Deleted Hospital', email: 'clinicDel@gshealth.test', phone: '9000010003', role: 'CLINIC', status: 'DELETED', is_deleted: true, deleted_at: '2026-11-20T00:00:00.000Z', city: 'Hyderabad', pincode: '500081' },
        { id: IDS.clinicInactiveUser, name: 'Suspended Care Clinic', email: 'clinicInact@gshealth.test', phone: '9000010004', role: 'CLINIC', status: 'DEACTIVATED', city: 'Hyderabad', pincode: '500081' },

        { id: IDS.docActiveUser, name: 'Dr. Kavya Menon', email: 'kavya@gshealth.test', phone: '9000020001', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad', pincode: '500081' },
        { id: IDS.docDeletedUser, name: 'Dr. Deleted Specialist', email: 'deldoc@gshealth.test', phone: '9000020002', role: 'DOCTOR', status: 'DELETED', is_deleted: true, deleted_at: '2026-11-21T00:00:00.000Z', city: 'Hyderabad', pincode: '500081' },
        { id: IDS.docClinicAUser, name: 'Dr. Arjun Sunrise', email: 'arjun@gshealth.test', phone: '9000020003', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034' },

        { id: IDS.patClinicA1, name: 'Rohan Sharma', email: 'rohan@gshealth.test', phone: '9888800001', role: 'Patient', status: 'ACTIVE', age: '34', gender: 'Male', city: 'Hyderabad', pincode: '500034', address: 'Road No 10, Banjara Hills' },
        { id: IDS.patClinicA2, name: 'Sneha Reddy', email: 'sneha@gshealth.test', phone: '9888800002', role: 'Patient', status: 'ACTIVE', age: '28', gender: 'Female', city: 'Hyderabad', pincode: '500034', address: 'Jubilee Hills' },
        { id: IDS.patClinicADeleted, name: 'Deleted ClinicA Patient', email: 'delpat@gshealth.test', phone: '9888800003', role: 'Patient', status: 'DELETED', is_deleted: true, deleted_at: '2026-11-22T00:00:00.000Z', age: '41', gender: 'Male', city: 'Hyderabad', pincode: '500034' },
        { id: IDS.patClinicB1, name: 'Priya ClinicB Only', email: 'priyaB@gshealth.test', phone: '9888800004', role: 'Patient', status: 'ACTIVE', age: '31', gender: 'Female', city: 'Hyderabad', pincode: '500081', address: 'Madhapur' },
    ],
    clinics: [
        { id: IDS.clinicA, user_id: IDS.clinicAUser, clinic_name: 'Sunrise Multispeciality Clinic', address: 'Road No 10, Banjara Hills', location: 'Banjara Hills, Hyderabad', city: 'Hyderabad', state: 'Telangana', pincode: '500034', phone: '9000010001', status: 'ACTIVE', is_active: true, verification_status: 'APPROVED', verified: true },
        { id: IDS.clinicB, user_id: IDS.clinicBUser, clinic_name: 'Apollo Heart Hospital', address: 'Hitech City Main Road', location: 'Madhapur, Hyderabad', city: 'Hyderabad', state: 'Telangana', pincode: '500081', phone: '9000010002', status: 'ACTIVE', is_active: true, verification_status: 'APPROVED', verified: true },
        { id: IDS.clinicDeleted, user_id: IDS.clinicDeletedUser, clinic_name: 'Closed Deleted Hospital', address: 'Old Town', location: 'Hyderabad', city: 'Hyderabad', state: 'Telangana', pincode: '500081', phone: '9000010003', status: 'DELETED', is_deleted: true, is_active: false },
        { id: IDS.clinicInactive, user_id: IDS.clinicInactiveUser, clinic_name: 'Suspended Care Clinic', address: 'Kukatpally', location: 'Hyderabad', city: 'Hyderabad', state: 'Telangana', pincode: '500072', phone: '9000010004', status: 'DEACTIVATED', is_active: false },
    ],
    dentists: [
        { id: IDS.docActive, user_id: IDS.docActiveUser, clinic_id: IDS.clinicB, name: 'Dr. Kavya Menon', speciality: 'Cardiology', qualifications: 'MBBS, MD, DM', clinic_name: 'Apollo Heart Hospital', clinic_address: 'Hitech City Main Road', city: 'Hyderabad', pincode: '500081', availability_status: 'Available', is_available: true, status: 'ACTIVE', verification_status: 'APPROVED' },
        { id: IDS.docDeleted, user_id: IDS.docDeletedUser, clinic_id: IDS.clinicB, name: 'Dr. Deleted Specialist', speciality: 'Cardiology', qualifications: 'MBBS, MD', clinic_name: 'Apollo Heart Hospital', city: 'Hyderabad', pincode: '500081', availability_status: 'Available', is_available: true, status: 'DELETED', is_deleted: true },
        { id: IDS.docClinicA, user_id: IDS.docClinicAUser, clinic_id: IDS.clinicA, name: 'Dr. Arjun Sunrise', speciality: 'General Medicine', qualifications: 'MBBS, MD', clinic_name: 'Sunrise Multispeciality Clinic', clinic_address: 'Road No 10, Banjara Hills', city: 'Hyderabad', pincode: '500034', availability_status: 'Available', is_available: true, status: 'ACTIVE', verification_status: 'APPROVED' },
    ],
    appointments: [
        // Clinic A's own patients
        { id: 'appt-a-1', patient_id: IDS.patClinicA1, clinic_id: IDS.clinicA, clinic_name: 'Sunrise Multispeciality Clinic', dentist_id: IDS.docClinicA, status: 'Completed', appointment_date: '2026-11-28', time_slot: '10:00 AM' },
        { id: 'appt-a-2', patient_id: IDS.patClinicA2, clinic_id: IDS.clinicA, clinic_name: 'Sunrise Multispeciality Clinic', dentist_id: IDS.docClinicA, status: 'Confirmed', appointment_date: '2026-11-29', time_slot: '11:30 AM' },
        // Soft-deleted patient previously visited Clinic A
        { id: 'appt-a-del', patient_id: IDS.patClinicADeleted, clinic_id: IDS.clinicA, clinic_name: 'Sunrise Multispeciality Clinic', dentist_id: IDS.docClinicA, status: 'Completed', appointment_date: '2026-11-15', time_slot: '09:00 AM' },
        // Clinic B's patient (MUST NEVER be visible or referable by Clinic A!)
        { id: 'appt-b-1', patient_id: IDS.patClinicB1, clinic_id: IDS.clinicB, clinic_name: 'Apollo Heart Hospital', dentist_id: IDS.docActive, status: 'Confirmed', appointment_date: '2026-11-28', time_slot: '02:00 PM' },
    ],
    patient_problem_requests: [],
    dentist_suggestions: [],
    patient_clinics: [],
    patient_doctors: [],
    medical_records: [],
    notifications: [],
    referrals: [],
};

function makeQueryBuilder(table) {
    const filters = [];
    let pendingInsert = null;
    let pendingUpdate = null;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'in') return f.vals.map(String).includes(String(row[f.col] ?? ''));
        if (f.type === 'ilike') {
            const needle = String(f.val ?? '').replace(/%/g, '').toLowerCase();
            return String(row[f.col] ?? '').toLowerCase().includes(needle);
        }
        if (f.type === 'or') {
            return f.expr.split(',').some((clause) => {
                const m = clause.trim().match(/^(\w+)\.(eq|ilike)\.(.+)$/);
                if (!m) return false;
                if (m[2] === 'ilike') {
                    const needle = m[3].replace(/%/g, '').toLowerCase();
                    return String(row[m[1]] ?? '').toLowerCase().includes(needle);
                }
                return String(row[m[1]] ?? '') === m[3];
            });
        }
        return true;
    });

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        if (pendingInsert) {
            const items = Array.isArray(pendingInsert) ? pendingInsert : [pendingInsert];
            const inserted = items.map((item, idx) => {
                const n = list.length + idx + 1;
                const hex = String(n).padStart(12, '0');
                const row = {
                    id: item.id || `99999999-9999-4999-8999-${hex}`,
                    created_at: new Date().toISOString(),
                    ...item,
                };
                list.push(row);
                return { ...row };
            });
            return { data: singleMode ? (inserted[0] || null) : inserted, error: null };
        }
        if (pendingUpdate) {
            const updated = [];
            for (const row of list) {
                if (matches(row)) {
                    Object.assign(row, pendingUpdate);
                    updated.push({ ...row });
                }
            }
            return { data: singleMode ? (updated[0] || null) : updated, error: null };
        }
        const matched = list.filter(matches).map((r) => ({ ...r }));
        if (singleMode === 'single') {
            if (matched.length === 0) return { data: null, error: { message: 'Row not found' } };
            return { data: matched[0], error: null };
        }
        if (singleMode === 'maybeSingle') {
            return { data: matched[0] || null, error: null };
        }
        return { data: matched, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(col, val) { filters.push({ type: 'eq', col, val }); return builder; },
        in(col, vals) { filters.push({ type: 'in', col, vals: vals || [] }); return builder; },
        ilike(col, val) { filters.push({ type: 'ilike', col, val }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        order() { return builder; },
        limit() { return builder; },
        insert(payload) { pendingInsert = payload; return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        single() { return execute('single'); },
        maybeSingle() { return execute('maybeSingle'); },
        then(resolve, reject) { return execute().then(resolve, reject); },
    };
    return builder;
}

const mockClient = {
    from: (table) => makeQueryBuilder(table),
    auth: {
        admin: {
            createUser: async () => ({ data: { user: { id: 'unused' } }, error: null }),
            listUsers: async () => ({ data: { users: [] }, error: null }),
        },
    },
};

supabaseConfig.supabaseAdmin = mockClient;
supabaseConfig.supabase = mockClient;

const app = require('../src/app');

function signToken(payload) {
    return jwt.sign(payload, getJwtSecret(), { expiresIn: '1h' });
}

async function apiRequest(server, { method = 'GET', path, token, body }) {
    const addr = server.address();
    const payloadStr = body ? JSON.stringify(body) : null;
    return new Promise((resolve, reject) => {
        const req = http.request({
            hostname: '127.0.0.1',
            port: addr.port,
            path,
            method,
            headers: {
                ...(token ? { Authorization: `Bearer ${token}` } : {}),
                ...(payloadStr ? {
                    'Content-Type': 'application/json',
                    'Content-Length': Buffer.byteLength(payloadStr),
                } : {}),
            },
        }, (res) => {
            let raw = '';
            res.on('data', (chunk) => { raw += chunk; });
            res.on('end', () => {
                try {
                    resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : {} });
                } catch {
                    resolve({ status: res.statusCode, body: { raw } });
                }
            });
        });
        req.on('error', reject);
        if (payloadStr) req.write(payloadStr);
        req.end();
    });
}

let server;
let tokenClinicA;
let tokenClinicB;
let tokenDoctor;
let tokenPatient;

test.before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));

    tokenClinicA = signToken({
        id: IDS.clinicAUser,
        role: 'CLINIC',
        clinicId: IDS.clinicA,
        clinicName: 'Sunrise Multispeciality Clinic',
        email: 'clinicA@gshealth.test',
    });
    tokenClinicB = signToken({
        id: IDS.clinicBUser,
        role: 'CLINIC',
        clinicId: IDS.clinicB,
        clinicName: 'Apollo Heart Hospital',
        email: 'clinicB@gshealth.test',
    });
    tokenDoctor = signToken({
        id: IDS.docActiveUser,
        role: 'DOCTOR',
        dentistId: IDS.docActive,
        email: 'kavya@gshealth.test',
    });
    tokenPatient = signToken({
        id: IDS.patClinicA1,
        role: 'Patient',
        email: 'rohan@gshealth.test',
    });
});

test.after(async () => {
    if (server) {
        await new Promise((resolve) => server.close(resolve));
    }
});

test('Scenario 3 & 7: Clinic A sees ONLY its own active patients (excludes Clinic B patients & deleted patients)', async () => {
    const res = await apiRequest(server, {
        path: '/api/v1/clinic/patients',
        token: tokenClinicA,
    });
    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);

    const ids = (res.body.patients || []).map((p) => p.id);
    assert.ok(ids.includes(IDS.patClinicA1), 'Clinic A own patient 1 should be returned');
    assert.ok(ids.includes(IDS.patClinicA2), 'Clinic A own patient 2 should be returned');
    assert.ok(!ids.includes(IDS.patClinicB1), 'Clinic B patient MUST NOT be returned to Clinic A');
    assert.ok(!ids.includes(IDS.patClinicADeleted), 'Deleted patient MUST be excluded from Clinic A patient list');

    // Search by phone number
    const searchRes = await apiRequest(server, {
        path: '/api/v1/clinic/patients?search=9888800001',
        token: tokenClinicA,
    });
    assert.equal(searchRes.status, 200);
    assert.equal(searchRes.body.patients.length, 1);
    assert.equal(searchRes.body.patients[0].id, IDS.patClinicA1);

    // Direct lookup of Clinic B patient by ID MUST return 403
    const crossLookup = await apiRequest(server, {
        path: `/api/v1/clinic/patients/${IDS.patClinicB1}`,
        token: tokenClinicA,
    });
    assert.equal(crossLookup.status, 403);
});

test('Scenario 7: Destination search returns empty by default and excludes self-clinic, deleted, and inactive destinations', async () => {
    // Empty query MUST return empty results (do not display all clinics/doctors by default)
    const emptyRes = await apiRequest(server, {
        path: '/api/v1/clinic/referrals/destinations?type=all&q=',
        token: tokenClinicA,
    });
    assert.equal(emptyRes.status, 200);
    assert.equal(emptyRes.body.clinics.length, 0);
    assert.equal(emptyRes.body.doctors.length, 0);

    // Search clinics in Hyderabad -> returns Clinic B, excludes Clinic A (self), Deleted Clinic, Inactive Clinic
    const clinicSearch = await apiRequest(server, {
        path: '/api/v1/clinic/referrals/destinations?type=clinic&q=Hyderabad',
        token: tokenClinicA,
    });
    assert.equal(clinicSearch.status, 200);
    const clinicIds = (clinicSearch.body.clinics || []).map((c) => c.id);
    assert.ok(clinicIds.includes(IDS.clinicB), 'Active destination Clinic B should appear');
    assert.ok(!clinicIds.includes(IDS.clinicA), 'Self-clinic Clinic A MUST be excluded');
    assert.ok(!clinicIds.includes(IDS.clinicDeleted), 'Deleted clinic MUST be excluded');
    assert.ok(!clinicIds.includes(IDS.clinicInactive), 'Inactive/deactivated clinic MUST be excluded');

    // Search doctors by speciality 'Cardiology' -> returns Dr. Kavya Menon, excludes Dr. Deleted Specialist
    const docSearch = await apiRequest(server, {
        path: '/api/v1/clinic/referrals/destinations?type=doctor&q=Cardiology',
        token: tokenClinicA,
    });
    assert.equal(docSearch.status, 200);
    const docIds = (docSearch.body.doctors || []).map((d) => d.id);
    assert.ok(docIds.includes(IDS.docActive), 'Active Cardiology specialist should appear');
    assert.ok(!docIds.includes(IDS.docDeleted), 'Deleted doctor MUST be excluded');
});

test('Scenario 1, 4 & 6: Clinic A refers own patient to Clinic B; Clinic B views incoming; Clinic A tracks outgoing & receives status notifications', async () => {
    const createRes = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicA1,
            clinicId: IDS.clinicB,
            referralReason: 'Tertiary cardiac evaluation required',
            notes: 'Patient has elevated troponin levels.',
        },
    });
    assert.equal(createRes.status, 201, `Expected 201, got ${createRes.status}: ${JSON.stringify(createRes.body)}`);
    assert.equal(createRes.body.success, true);

    const createdRef = createRes.body.referral;
    assert.equal(createdRef.destinationType, 'clinic');
    assert.equal(createdRef.destinationClinicId, IDS.clinicB);
    assert.equal(createdRef.referrerType, 'Clinic');
    assert.equal(createdRef.referrerName, 'Sunrise Multispeciality Clinic');
    assert.equal(createdRef.referrerPhone, '9000010001');
    assert.equal(createdRef.referralReason, 'Tertiary cardiac evaluation required');
    assert.equal(createdRef.notes, 'Patient has elevated troponin levels.');

    // Verify notification sent to destination Clinic B with referring clinic name & contact
    const destNotif = dbState.notifications.find(
        (n) => n.recipient_role === 'Clinic' && n.recipient_id === IDS.clinicB && n.type === 'clinic_new_referral'
    );
    assert.ok(destNotif, 'Destination Clinic B should receive new referral notification');
    assert.ok(destNotif.message.includes('Sunrise Multispeciality Clinic'));
    assert.ok(destNotif.message.includes('9000010001'));

    // Scenario 4: Clinic B views incoming referrals addressed to it
    const clinicBList = await apiRequest(server, {
        path: '/api/v1/referrals/clinic',
        token: tokenClinicB,
    });
    assert.equal(clinicBList.status, 200);
    assert.ok(
        clinicBList.body.incomingReferrals.some((r) => r.id === createdRef.id),
        'Clinic B should see referral in incomingReferrals'
    );
    const incomingOnB = clinicBList.body.incomingReferrals.find((r) => r.id === createdRef.id);
    assert.equal(incomingOnB.direction, 'incoming');
    assert.equal(incomingOnB.referrerName, 'Sunrise Multispeciality Clinic');
    assert.equal(incomingOnB.referrerPhone, '9000010001');

    // Scenario 6: Referring Clinic A sees referral in outgoingReferrals
    const clinicAList = await apiRequest(server, {
        path: '/api/v1/referrals/clinic',
        token: tokenClinicA,
    });
    assert.equal(clinicAList.status, 200);
    assert.ok(
        clinicAList.body.outgoingReferrals.some((r) => r.id === createdRef.id),
        'Clinic A should see referral in outgoingReferrals'
    );

    // Referring Clinic A CANNOT accept its own outgoing referral
    const selfAccept = await apiRequest(server, {
        method: 'PATCH',
        path: `/api/v1/referrals/${createdRef.id}/accept`,
        token: tokenClinicA,
        body: {},
    });
    assert.equal(selfAccept.status, 403);

    // Destination Clinic B accepts the referral -> Referring Clinic A MUST be notified!
    const acceptByB = await apiRequest(server, {
        method: 'PATCH',
        path: `/api/v1/referrals/${createdRef.id}/accept`,
        token: tokenClinicB,
        body: {},
    });
    assert.equal(acceptByB.status, 200);
    assert.equal(acceptByB.body.referral.status, 'Accepted');

    const acceptedNotifForClinicA = dbState.notifications.find(
        (n) =>
            n.recipient_role === 'Clinic' &&
            (n.recipient_id === IDS.clinicA || n.recipient_id === IDS.clinicAUser) &&
            n.type === 'REFERRAL_ACCEPTED'
    );
    assert.ok(acceptedNotifForClinicA, 'Referring Clinic A should receive REFERRAL_ACCEPTED notification');

    // Destination Clinic B marks status as Completed -> Referring Clinic A receives status update notification
    const completeByB = await apiRequest(server, {
        method: 'PATCH',
        path: `/api/v1/referrals/${createdRef.id}/status`,
        token: tokenClinicB,
        body: { status: 'Completed' },
    });
    assert.equal(completeByB.status, 200);
    assert.equal(completeByB.body.referral.status, 'Completed');

    const statusNotifForClinicA = dbState.notifications.find(
        (n) =>
            n.recipient_role === 'Clinic' &&
            (n.recipient_id === IDS.clinicA || n.recipient_id === IDS.clinicAUser) &&
            n.type === 'REFERRAL_COMPLETED'
    );
    assert.ok(statusNotifForClinicA, 'Referring Clinic A should receive REFERRAL_COMPLETED notification');
});

test('Scenario 2 & 5: Clinic A refers own patient to Individual Doctor; Destination Doctor sees referral with Clinic A name & phone', async () => {
    const createRes = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicA2,
            doctorId: IDS.docActive,
            referralReason: 'Specialist cardiology consult for arrhythmia',
            notes: 'ECG attached at clinic reception.',
        },
    });
    assert.equal(createRes.status, 201, `Expected 201, got ${createRes.status}: ${JSON.stringify(createRes.body)}`);
    const ref = createRes.body.referral;
    assert.equal(ref.destinationType, 'doctor');
    assert.equal(ref.destinationDoctorId, IDS.docActive);
    assert.equal(ref.referrerType, 'Clinic');
    assert.equal(ref.referrerName, 'Sunrise Multispeciality Clinic');
    assert.equal(ref.referrerPhone, '9000010001');

    // Scenario 5: Destination Doctor fetches their referrals and sees Clinic A's name and phone
    const docRefs = await apiRequest(server, {
        path: `/api/v1/referrals/doctor?doctorId=${IDS.docActive}`,
        token: tokenDoctor,
    });
    assert.equal(docRefs.status, 200);
    const received = (docRefs.body.referrals || []).find((r) => r.id === ref.id);
    assert.ok(received, 'Destination doctor should see referral addressed to them');
    assert.equal(received.referrerType, 'Clinic');
    assert.equal(received.referrerName, 'Sunrise Multispeciality Clinic');
    assert.equal(received.referrerPhone, '9000010001');

    // Doctor rejects referral -> Referring Clinic A receives REFERRAL_REJECTED notification
    const rejectRes = await apiRequest(server, {
        method: 'PATCH',
        path: `/api/v1/referrals/${ref.id}/reject`,
        token: tokenDoctor,
        body: { rejectionReason: 'Doctor on conference leave' },
    });
    assert.equal(rejectRes.status, 200);
    const rejectedNotifForClinicA = dbState.notifications.find(
        (n) =>
            n.recipient_role === 'Clinic' &&
            (n.recipient_id === IDS.clinicA || n.recipient_id === IDS.clinicAUser) &&
            n.type === 'REFERRAL_REJECTED'
    );
    assert.ok(rejectedNotifForClinicA, 'Referring Clinic A should receive REFERRAL_REJECTED notification');
});

test('Scenario 3, 7 & 8: Rejects Clinic B patient, deleted accounts, inactive clinics, self-referral, missing reason, and unauthorized API access', async () => {
    // 1. Clinic A attempting to refer Clinic B's patient -> 403
    const crossPatientRef = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicB1,
            clinicId: IDS.clinicB,
            referralReason: 'Unauthorized cross-clinic patient attempt',
        },
    });
    assert.equal(crossPatientRef.status, 403);
    assert.equal(crossPatientRef.body.code, 'CLINIC_PATIENT_ACCESS_DENIED');

    // 2. Deleted patient -> 400
    const deletedPatientRef = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicADeleted,
            clinicId: IDS.clinicB,
            referralReason: 'Deleted patient check',
        },
    });
    assert.equal(deletedPatientRef.status, 400);
    assert.equal(deletedPatientRef.body.code, 'PATIENT_ACCOUNT_DELETED');

    // 3. Deleted destination clinic -> 400
    const deletedClinicRef = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicA1,
            clinicId: IDS.clinicDeleted,
            referralReason: 'Deleted clinic check',
        },
    });
    assert.equal(deletedClinicRef.status, 400);
    assert.equal(deletedClinicRef.body.code, 'CLINIC_ACCOUNT_DELETED');

    // 4. Inactive/deactivated destination clinic -> 409
    const inactiveClinicRef = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicA1,
            clinicId: IDS.clinicInactive,
            referralReason: 'Inactive clinic check',
        },
    });
    assert.equal(inactiveClinicRef.status, 409);
    assert.equal(inactiveClinicRef.body.code, 'CLINIC_UNAVAILABLE');

    // 5. Deleted destination doctor -> 400
    const deletedDocRef = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicA1,
            doctorId: IDS.docDeleted,
            referralReason: 'Deleted doctor check',
        },
    });
    assert.equal(deletedDocRef.status, 400);
    assert.equal(deletedDocRef.body.code, 'DOCTOR_ACCOUNT_DELETED');

    // 6. Self-clinic referral -> 400
    const selfClinicRef = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicA1,
            clinicId: IDS.clinicA,
            referralReason: 'Self clinic referral',
        },
    });
    assert.equal(selfClinicRef.status, 400);
    assert.equal(selfClinicRef.body.code, 'SELF_CLINIC_REFERRAL_NOT_ALLOWED');

    // 7. Missing mandatory Referral Reason -> 400
    const missingReasonRef = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referredPatientId: IDS.patClinicA1,
            clinicId: IDS.clinicB,
            referralReason: '   ',
        },
    });
    assert.equal(missingReasonRef.status, 400);

    // 8. Clinic A spoofing referrerId as Clinic B -> 403
    const spoofedRef = await apiRequest(server, {
        method: 'POST',
        path: '/api/v1/referrals',
        token: tokenClinicA,
        body: {
            referrerPatientId: IDS.clinicB,
            referredPatientId: IDS.patClinicA1,
            doctorId: IDS.docActive,
            referralReason: 'Spoof attempt',
        },
    });
    assert.equal(spoofedRef.status, 403);
    assert.equal(spoofedRef.body.code, 'CLINIC_REFERRER_MISMATCH');

    // 9. Unauthorized direct API requests (401 without token, 403 for Patient/Doctor, 403 for cross-clinic query)
    const noAuth = await apiRequest(server, { path: '/api/v1/clinic/patients' });
    assert.equal(noAuth.status, 401);

    const patCallingClinicPatients = await apiRequest(server, {
        path: '/api/v1/clinic/patients',
        token: tokenPatient,
    });
    assert.equal(patCallingClinicPatients.status, 403);

    const docCallingClinicDest = await apiRequest(server, {
        path: '/api/v1/clinic/referrals/destinations?type=clinic&q=Apollo',
        token: tokenDoctor,
    });
    assert.equal(docCallingClinicDest.status, 403);

    const crossClinicList = await apiRequest(server, {
        path: `/api/v1/referrals/clinic?clinicId=${IDS.clinicB}`,
        token: tokenClinicA,
    });
    assert.equal(crossClinicList.status, 403);
});
