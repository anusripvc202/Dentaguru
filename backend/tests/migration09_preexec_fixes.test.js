/**
 * GS Health — Migration 09 Pre-Execution Fixes Backend Test Suite
 *
 * Strictly isolated in-memory mocks (zero Supabase connections, zero SQL, zero DB mutations).
 * Covers:
 *   1. Admin Profile Update (PUT /auth/admin/profile) + validation + privilege-escalation rejection + login persistence
 *   2. Clinic Manager Profile Update (PUT /auth/clinic/profile) + validation + privilege-escalation rejection + login persistence
 *   3. Doctor Decline Problem Request (PATCH /problem-requests/:id/decline) + ownership/status validation + truthful error + ALL_ADMINS notif
 *   4. Patient Problem Requests (POST & GET /patient/problem-requests) with preferredDoctorId/preferredDoctorName preservation
 *   5. Trusted Backend Notifications (POST /clinics/ad-requests & POST /records/share)
 *
 * Run: node --test tests/migration09_preexec_fixes.test.js
 */

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const jwt = require('jsonwebtoken');
const bcrypt = require('bcryptjs');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'gs_health_migration09_preexec_test_secret_123456789';

const app = require('../src/app');
const Schemas = require('../src/models/Schemas');
const { supabaseAdmin } = require('../src/config/supabase');

function signToken(user) {
    return jwt.sign(
        { id: user.id, email: user.email, name: user.name, role: user.role, permissions: user.permissions || [] },
        process.env.JWT_SECRET,
        { expiresIn: '1h' }
    );
}

function createRequester(server) {
    const { port } = server.address();
    return (method, urlPath, headers = {}, body = null) => new Promise((resolve, reject) => {
        const payload = body ? JSON.stringify(body) : null;
        const req = http.request({
            hostname: '127.0.0.1',
            port,
            path: urlPath,
            method,
            headers: {
                ...(payload ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) } : {}),
                ...headers,
            },
        }, (res) => {
            let raw = '';
            res.on('data', (c) => { raw += c; });
            res.on('end', () => {
                let json = {};
                try { json = raw ? JSON.parse(raw) : {}; } catch (_) { json = { raw }; }
                resolve({ status: res.statusCode, json });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('Migration 09 Pre-Execution Backend Fixes (Isolated In-Memory Mocks)', async (t) => {
    const orig = {
        userFindById: Schemas.User.findById,
        userFindOne: Schemas.User.findOne,
        userFind: Schemas.User.find,
        userFindByIdAndUpdate: Schemas.User.findByIdAndUpdate,
        dentistFindById: Schemas.Dentist.findById,
        dentistFindOne: Schemas.Dentist.findOne,
        clinicFindOne: Schemas.Clinic.findOne,
        pprCreate: Schemas.PatientProblemRequest.create,
        pprFind: Schemas.PatientProblemRequest.find,
        pprFindById: Schemas.PatientProblemRequest.findById,
        pprFindByIdAndUpdate: Schemas.PatientProblemRequest.findByIdAndUpdate,
        dsCreate: Schemas.DentistSuggestion.create,
        notifCreate: Schemas.Notification.create,
        mrFindById: Schemas.MedicalRecord.findById,
        mrFindByIdAndUpdate: Schemas.MedicalRecord.findByIdAndUpdate,
        supaFrom: supabaseAdmin.from,
        supaAuthUpdate: supabaseAdmin.auth?.admin?.updateUserById,
    };

    const passwordHash = await bcrypt.hash('TestPass@123', 6);

    const IDS = {
        admin: '11111111-1111-4111-8111-111111111111',
        subAdmin: '22222222-2222-4222-8222-222222222222',
        clinicUser: '33333333-3333-4333-8333-333333333333',
        clinicId: '33333333-3333-4333-8333-cccccccccccc',
        patientA: '44444444-4444-4444-8444-444444444444',
        patientB: '55555555-5555-4555-8555-555555555555',
        doctorAUser: '66666666-6666-4666-8666-666666666666',
        doctorATable: '66666666-6666-4666-8666-dddddddddddd',
        doctorBUser: '77777777-7777-4777-8777-777777777777',
        doctorBTable: '77777777-7777-4777-8777-dddddddddddd',
        reqAssigned: '88888888-8888-4888-8888-888888888888',
        reqConfirmed: '88888888-8888-4888-8888-999999999999',
        recordA: '99999999-9999-4999-8999-999999999999',
    };

    const dbUsers = new Map([
        [IDS.admin, { id: IDS.admin, name: 'Main Admin', email: 'admin@gshealth.test', phone: '+919000000001', password: passwordHash, role: 'Admin', status: 'ACTIVE', city: 'Hyderabad', device_token: '{}', refresh_tokens: [] }],
        [IDS.subAdmin, { id: IDS.subAdmin, name: 'Coord Sub', email: 'sub@gshealth.test', phone: '+919000000002', password: passwordHash, role: 'Sub-Admin', status: 'ACTIVE', city: 'Hyderabad', device_token: '{}', refresh_tokens: [] }],
        [IDS.clinicUser, { id: IDS.clinicUser, name: 'Clinic Mgr', email: 'clinic@gshealth.test', phone: '+919000000003', password: passwordHash, role: 'Clinic', status: 'ACTIVE', city: 'Mumbai', device_token: '{}', refresh_tokens: [] }],
        [IDS.patientA, { id: IDS.patientA, name: 'Patient A', email: 'pa@gshealth.test', phone: '+919000000004', password: passwordHash, role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana', pincode: '500001', device_token: '{}' }],
        [IDS.patientB, { id: IDS.patientB, name: 'Patient B', email: 'pb@gshealth.test', phone: '+919000000005', password: passwordHash, role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana', pincode: '500001', device_token: '{}' }],
        [IDS.doctorAUser, { id: IDS.doctorAUser, name: 'Dr. Alpha', email: 'doca@gshealth.test', phone: '+919000000006', password: passwordHash, role: 'Dentist', status: 'ACTIVE', city: 'Hyderabad', device_token: '{}' }],
        [IDS.doctorBUser, { id: IDS.doctorBUser, name: 'Dr. Beta', email: 'docb@gshealth.test', phone: '+919000000007', password: passwordHash, role: 'Dentist', status: 'ACTIVE', city: 'Hyderabad', device_token: '{}' }],
    ]);

    const dbDentists = new Map([
        [IDS.doctorATable, { id: IDS.doctorATable, user_id: IDS.doctorAUser, name: 'Dr. Alpha', speciality: 'Cardiology', availability_status: 'Available', is_available: true }],
        [IDS.doctorBTable, { id: IDS.doctorBTable, user_id: IDS.doctorBUser, name: 'Dr. Beta', speciality: 'Orthopedics', availability_status: 'Available', is_available: true }],
    ]);

    const dbClinics = new Map([
        [IDS.clinicId, { id: IDS.clinicId, user_id: IDS.clinicUser, clinic_name: 'Sunrise Health Center', location: 'Mumbai', city: 'Mumbai' }],
    ]);

    const dbProblemRequests = new Map([
        [IDS.reqAssigned, {
            id: IDS.reqAssigned,
            patient_id: IDS.patientA,
            patient_name: 'Patient A',
            problem_category: 'Cardiology',
            problem_description: 'Chest discomfort',
            status: 'DENTIST_ASSIGNED',
            suggested_dentist_id: IDS.doctorATable,
            admin_notes: 'Assigned to Dr. Alpha'
        }],
        [IDS.reqConfirmed, {
            id: IDS.reqConfirmed,
            patient_id: IDS.patientA,
            patient_name: 'Patient A',
            problem_category: 'Cardiology',
            problem_description: 'Follow up',
            status: 'DENTIST_ACCEPTED',
            suggested_dentist_id: IDS.doctorATable,
            admin_notes: 'Already accepted'
        }],
    ]);

    const dbRecords = new Map([
        [IDS.recordA, {
            id: IDS.recordA,
            patient_id: IDS.patientA,
            diagnosis: 'ECG Report',
            notes: JSON.stringify({ title: 'ECG Report', category: 'Lab Report', sharedWith: [] }),
            created_at: new Date().toISOString(),
        }],
    ]);

    const dbSuggestions = [];
    const dbNotifications = [];
    let simulatePprUpdateFailure = false;

    // Install in-memory mocks
    Schemas.User.findById = async (id) => dbUsers.get(String(id)) || null;
    Schemas.User.findOne = async (q = {}) => {
        for (const u of dbUsers.values()) {
            if (q.id && u.id === q.id) return u;
            if (q.email && u.email.toLowerCase() === String(q.email).toLowerCase()) return u;
            if (q.phone && u.phone === q.phone) return u;
        }
        return null;
    };
    Schemas.User.find = async (q = {}) => {
        const list = Array.from(dbUsers.values());
        if (q.role && typeof q.role === 'string') {
            return list.filter(u => u.role.toLowerCase() === q.role.toLowerCase());
        }
        if (q.role && q.role.$in) {
            const set = new Set(q.role.$in.map(r => r.toLowerCase()));
            return list.filter(u => set.has(u.role.toLowerCase()));
        }
        return list;
    };
    Schemas.User.findByIdAndUpdate = async (id, patch) => {
        const cur = dbUsers.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch };
        dbUsers.set(String(id), next);
        return next;
    };
    Schemas.Dentist.findById = async (id) => dbDentists.get(String(id)) || null;
    Schemas.Dentist.findOne = async (q = {}) => {
        const conds = Array.isArray(q.$or) ? q.$or : [q];
        for (const d of dbDentists.values()) {
            for (const c of conds) {
                if (c.id && d.id === c.id) return d;
                if (c.user_id && d.user_id === c.user_id) return d;
            }
        }
        return null;
    };
    Schemas.Clinic.findOne = async (q = {}) => {
        for (const c of dbClinics.values()) {
            if (q.user_id && c.user_id === q.user_id) return c;
            if (q.id && c.id === q.id) return c;
        }
        return null;
    };
    Schemas.PatientProblemRequest.create = async (payload) => {
        const id = `aaaaaaaa-aaaa-4aaa-8aaa-${String(dbProblemRequests.size + 1).padStart(12, '0')}`;
        const row = { id, created_at: new Date().toISOString(), ...payload };
        dbProblemRequests.set(id, row);
        return row;
    };
    Schemas.PatientProblemRequest.find = async (q = {}) => {
        const rows = Array.from(dbProblemRequests.values());
        if (q.patient_id?.$in) {
            const allowed = new Set(q.patient_id.$in.map(String));
            return rows.filter(r => allowed.has(String(r.patient_id)));
        }
        return rows;
    };
    Schemas.PatientProblemRequest.findById = async (id) => dbProblemRequests.get(String(id)) || null;
    Schemas.PatientProblemRequest.findByIdAndUpdate = async (id, patch) => {
        if (simulatePprUpdateFailure) return null;
        const cur = dbProblemRequests.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch };
        dbProblemRequests.set(String(id), next);
        return next;
    };
    Schemas.DentistSuggestion.create = async (row) => {
        dbSuggestions.push(row);
        return row;
    };
    Schemas.Notification.create = async (row) => {
        const created = { id: `notif-${dbNotifications.length + 1}`, ...row };
        dbNotifications.push(created);
        return created;
    };
    Schemas.MedicalRecord.findById = async (id) => dbRecords.get(String(id)) || null;
    Schemas.MedicalRecord.findByIdAndUpdate = async (id, patch) => {
        const cur = dbRecords.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch };
        dbRecords.set(String(id), next);
        return next;
    };
    supabaseAdmin.from = () => ({
        update: () => ({ eq: async () => ({ data: [], error: null }) }),
        select: () => ({ eq: async () => ({ data: [], error: null }) }),
    });
    if (supabaseAdmin.auth?.admin) {
        supabaseAdmin.auth.admin.updateUserById = async () => ({ data: {}, error: null });
    }

    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });
    const request = createRequester(server);

    const adminToken = signToken(dbUsers.get(IDS.admin));
    const subAdminToken = signToken(dbUsers.get(IDS.subAdmin));
    const clinicToken = signToken(dbUsers.get(IDS.clinicUser));
    const patientAToken = signToken(dbUsers.get(IDS.patientA));
    const patientBToken = signToken(dbUsers.get(IDS.patientB));
    const doctorAToken = signToken(dbUsers.get(IDS.doctorAUser));
    const doctorBToken = signToken(dbUsers.get(IDS.doctorBUser));

    t.after(async () => {
        await new Promise((resolve) => server.close(resolve));
        Schemas.User.findById = orig.userFindById;
        Schemas.User.findOne = orig.userFindOne;
        Schemas.User.find = orig.userFind;
        Schemas.User.findByIdAndUpdate = orig.userFindByIdAndUpdate;
        Schemas.Dentist.findById = orig.dentistFindById;
        Schemas.Dentist.findOne = orig.dentistFindOne;
        Schemas.Clinic.findOne = orig.clinicFindOne;
        Schemas.PatientProblemRequest.create = orig.pprCreate;
        Schemas.PatientProblemRequest.find = orig.pprFind;
        Schemas.PatientProblemRequest.findById = orig.pprFindById;
        Schemas.PatientProblemRequest.findByIdAndUpdate = orig.pprFindByIdAndUpdate;
        Schemas.DentistSuggestion.create = orig.dsCreate;
        Schemas.Notification.create = orig.notifCreate;
        Schemas.MedicalRecord.findById = orig.mrFindById;
        Schemas.MedicalRecord.findByIdAndUpdate = orig.mrFindByIdAndUpdate;
        supabaseAdmin.from = orig.supaFrom;
        if (supabaseAdmin.auth?.admin && orig.supaAuthUpdate) {
            supabaseAdmin.auth.admin.updateUserById = orig.supaAuthUpdate;
        }
    });

    await t.test('1. Admin profile endpoint enforces auth, role, field validation, blocks privilege escalation, and persists across re-login', async () => {
        const unauth = await request('PUT', '/api/v1/auth/admin/profile', {}, { name: 'Hacker', phone: '9876543210', location: 'Delhi' });
        assert.equal(unauth.status, 401);

        const patientTry = await request('PUT', '/api/v1/auth/admin/profile', { Authorization: `Bearer ${patientAToken}` }, { name: 'Fake Admin', phone: '9876543210', location: 'Delhi' });
        assert.equal(patientTry.status, 403);

        const subAdminTry = await request('PUT', '/api/v1/auth/admin/profile', { Authorization: `Bearer ${subAdminToken}` }, { name: 'Sub Admin', phone: '9876543210', location: 'Delhi' });
        assert.equal(subAdminTry.status, 403);

        const escalateRole = await request('PUT', '/api/v1/auth/admin/profile', { Authorization: `Bearer ${adminToken}` }, { name: 'Main Admin', phone: '9876543210', location: 'Bengaluru', role: 'SuperAdmin' });
        assert.equal(escalateRole.status, 403);

        const escalatePerms = await request('PUT', '/api/v1/auth/admin/profile', { Authorization: `Bearer ${adminToken}` }, { name: 'Main Admin', phone: '9876543210', permissions: ['ALL'] });
        assert.equal(escalatePerms.status, 403);

        const escalateStatus = await request('PUT', '/api/v1/auth/admin/profile', { Authorization: `Bearer ${adminToken}` }, { name: 'Main Admin', phone: '9876543210', status: 'INACTIVE' });
        assert.equal(escalateStatus.status, 403);

        const badPhone = await request('PUT', '/api/v1/auth/admin/profile', { Authorization: `Bearer ${adminToken}` }, { name: 'Main Admin', phone: '123', location: 'Bengaluru' });
        assert.equal(badPhone.status, 400);

        const ok = await request('PUT', '/api/v1/auth/admin/profile', { Authorization: `Bearer ${adminToken}` }, {
            name: 'Chief Admin Updated',
            phone: '+91 9876543210',
            location: 'Bengaluru HQ'
        });
        assert.equal(ok.status, 200);
        assert.equal(ok.json.success, true);
        assert.equal(ok.json.user.name, 'Chief Admin Updated');
        assert.equal(ok.json.user.location, 'Bengaluru HQ');
        assert.equal(dbUsers.get(IDS.admin).role, 'Admin');
        assert.equal(dbUsers.get(IDS.admin).status, 'ACTIVE');

        // Simulate logout + Express re-login and verify persistence
        const relogin = await request('POST', '/api/v1/auth/login', {}, {
            email: 'admin@gshealth.test',
            password: 'TestPass@123',
            role: 'Admin'
        });
        assert.equal(relogin.status, 200);
        assert.equal(relogin.json.user.name, 'Chief Admin Updated');
        assert.equal(relogin.json.user.phone, '+91 9876543210');
        assert.equal(relogin.json.user.location, 'Bengaluru HQ');
    });

    await t.test('2. Clinic Manager profile endpoint enforces auth, role, blocks privilege escalation, and persists across re-login', async () => {
        const unauth = await request('PUT', '/api/v1/auth/clinic/profile', {}, { name: 'Mgr', phone: '9123456789', location: 'Pune' });
        assert.equal(unauth.status, 401);

        const docTry = await request('PUT', '/api/v1/auth/clinic/profile', { Authorization: `Bearer ${doctorAToken}` }, { name: 'Mgr', phone: '9123456789', location: 'Pune' });
        assert.equal(docTry.status, 403);

        const escalate = await request('PUT', '/api/v1/auth/clinic/profile', { Authorization: `Bearer ${clinicToken}` }, { name: 'Mgr', phone: '9123456789', location: 'Pune', role: 'Admin' });
        assert.equal(escalate.status, 403);
        assert.equal(dbUsers.get(IDS.clinicUser).role, 'Clinic');

        const ok = await request('PUT', '/api/v1/auth/clinic/profile', { Authorization: `Bearer ${clinicToken}` }, {
            name: 'Priya Manager',
            phone: '+91 9123456789',
            location: 'Pune Central'
        });
        assert.equal(ok.status, 200);
        assert.equal(ok.json.success, true);
        assert.equal(ok.json.user.name, 'Priya Manager');
        assert.equal(ok.json.user.location, 'Pune Central');

        const relogin = await request('POST', '/api/v1/auth/login', {}, {
            email: 'clinic@gshealth.test',
            password: 'TestPass@123',
            role: 'Clinic'
        });
        assert.equal(relogin.status, 200);
        assert.equal(relogin.json.user.name, 'Priya Manager');
        assert.equal(relogin.json.user.location, 'Pune Central');
        assert.equal(relogin.json.user.managerName, 'Priya Manager');
    });

    await t.test('3. Doctor decline endpoint validates ownership, request status, truthful DB errors, and sends ALL_ADMINS notification', async () => {
        const unauth = await request('PATCH', `/api/v1/problem-requests/${IDS.reqAssigned}/decline`, {}, { reason: 'Busy' });
        assert.equal(unauth.status, 401);

        const patientTry = await request('PATCH', `/api/v1/problem-requests/${IDS.reqAssigned}/decline`, { Authorization: `Bearer ${patientAToken}` }, { reason: 'Busy' });
        assert.equal(patientTry.status, 403);

        const wrongDoc = await request('PATCH', `/api/v1/problem-requests/${IDS.reqAssigned}/decline`, { Authorization: `Bearer ${doctorBToken}` }, { reason: 'Not mine' });
        assert.equal(wrongDoc.status, 403);

        const alreadyAccepted = await request('PATCH', `/api/v1/problem-requests/${IDS.reqConfirmed}/decline`, { Authorization: `Bearer ${doctorAToken}` }, { reason: 'Too late' });
        assert.equal(alreadyAccepted.status, 409);

        simulatePprUpdateFailure = true;
        const dbErr = await request('PATCH', `/api/v1/problem-requests/${IDS.reqAssigned}/decline`, { Authorization: `Bearer ${doctorAToken}` }, { reason: 'Out of office' });
        assert.equal(dbErr.status, 500);
        assert.equal(dbErr.json.success, false);
        simulatePprUpdateFailure = false;

        const beforeNotifs = dbNotifications.length;
        const ok = await request('PATCH', `/api/v1/problem-requests/${IDS.reqAssigned}/decline`, { Authorization: `Bearer ${doctorAToken}` }, { reason: 'Out of office' });
        assert.equal(ok.status, 200);
        assert.equal(ok.json.success, true);
        assert.equal(dbProblemRequests.get(IDS.reqAssigned).status, 'PENDING_ADMIN_REVIEW');
        assert.equal(dbProblemRequests.get(IDS.reqAssigned).suggested_dentist_id, null);
        assert.ok(dbProblemRequests.get(IDS.reqAssigned).admin_notes.includes('Out of office'));
        assert.equal(dbNotifications.length, beforeNotifs + 1);
        assert.equal(dbNotifications[dbNotifications.length - 1].recipient_id, 'ALL_ADMINS');
        assert.equal(dbNotifications[dbNotifications.length - 1].type, 'referral_declined');
    });

    await t.test('4. Patient createProblemRequest preserves preferredDoctorId & preferredDoctorName and GET returns own requests', async () => {
        const created = await request('POST', '/api/v1/patient/problem-requests', { Authorization: `Bearer ${patientAToken}` }, {
            problemCategory: 'Cardiology Consultation',
            problemDescription: 'Need consultation with Dr. Alpha',
            preferredDoctorId: IDS.doctorATable,
            preferredDoctorName: 'Dr. Alpha'
        });
        assert.equal(created.status, 201);
        assert.equal(created.json.success, true);
        assert.equal(created.json.request.suggested_dentist_id, IDS.doctorATable);
        assert.equal(created.json.request.status, 'DENTIST_ASSIGNED');
        assert.ok(created.json.request.admin_notes.includes('Dr. Alpha'));
        assert.ok(dbSuggestions.some(s => s.dentist_id === IDS.doctorATable));

        const fetched = await request('GET', `/api/v1/patient/problem-requests?patientId=${IDS.patientA}`, { Authorization: `Bearer ${patientAToken}` });
        assert.equal(fetched.status, 200);
        assert.ok(fetched.json.requests.some(r => r.suggested_dentist_id === IDS.doctorATable));

        const crossPatient = await request('GET', `/api/v1/patient/problem-requests?patientId=${IDS.patientA}`, { Authorization: `Bearer ${patientBToken}` });
        assert.equal(crossPatient.status, 403);
    });

    await t.test('5. Trusted backend notification flows: Clinic Ad Request (ALL_ADMINS) & Record Sharing (Doctor)', async () => {
        const adUnauth = await request('POST', '/api/v1/clinics/ad-requests', {}, { headline: 'Summer Health Camp', targetAudience: 'Mumbai' });
        assert.equal(adUnauth.status, 401);

        const adPatient = await request('POST', '/api/v1/clinics/ad-requests', { Authorization: `Bearer ${patientAToken}` }, { headline: 'Summer Health Camp', targetAudience: 'Mumbai' });
        assert.equal(adPatient.status, 403);

        const adBad = await request('POST', '/api/v1/clinics/ad-requests', { Authorization: `Bearer ${clinicToken}` }, { headline: 'Hi', targetAudience: 'Mumbai' });
        assert.equal(adBad.status, 400);

        const adOk = await request('POST', '/api/v1/clinics/ad-requests', { Authorization: `Bearer ${clinicToken}` }, {
            clinicName: 'Spoofed Clinic Name',
            headline: 'Heart Checkup Offer',
            targetAudience: 'Mumbai Patients',
            notes: 'Run for 7 days'
        });
        assert.equal(adOk.status, 201);
        assert.equal(adOk.json.success, true);
        assert.equal(adOk.json.notification.recipient_id, 'ALL_ADMINS');
        assert.equal(adOk.json.notification.type, 'CLINIC_AD_REQUEST');
        // Uses canonical Clinic table name instead of spoofed body name
        assert.ok(adOk.json.notification.message.includes('Sunrise Health Center'));

        // Record sharing: Patient B blocked; Patient A succeeds and server dispatches RECORD_SHARED notification
        const shareForbidden = await request('POST', '/api/v1/records/share', { Authorization: `Bearer ${patientBToken}` }, {
            recordIds: [IDS.recordA],
            doctorId: IDS.doctorATable,
            doctorName: 'Dr. Alpha'
        });
        assert.equal(shareForbidden.status, 403);

        const notifCountBeforeShare = dbNotifications.length;
        const shareOk = await request('POST', '/api/v1/records/share', { Authorization: `Bearer ${patientAToken}` }, {
            recordIds: [IDS.recordA],
            doctorId: IDS.doctorATable,
            doctorName: 'Dr. Alpha'
        });
        assert.equal(shareOk.status, 200);
        assert.equal(shareOk.json.success, true);
        assert.equal(dbNotifications.length, notifCountBeforeShare + 1);
        assert.equal(dbNotifications[dbNotifications.length - 1].type, 'RECORD_SHARED');
        assert.equal(dbNotifications[dbNotifications.length - 1].recipient_role, 'Dentist');
    });

    await t.test('6. Migration 09 & Rollback 09 SQL safely guard optional tables (clinic_doctors, doctor_favourite_doctors, verification_audit_logs)', async () => {
        const fs = require('fs');
        const path = require('path');

        const migPath = path.join(__dirname, '..', 'migrations', '09_security_rls_and_patient_tracking.sql');
        const rbPath = path.join(__dirname, '..', 'migrations', '09_rollback_security_rls_and_patient_tracking.sql');
        const migSql = fs.readFileSync(migPath, 'utf8');
        const rbSql = fs.readFileSync(rbPath, 'utf8');

        // Separate transactional migration body (before COMMIT;) from read-only post-verification SELECTs
        const migBody = migSql.split(/\bCOMMIT\s*;/i)[0];
        const rbBody = rbSql.split(/\bCOMMIT\s*;/i)[0];

        const stripComments = (sql) => sql
            .split(/\r?\n/)
            .map((line) => line.replace(/--.*$/, ''))
            .join('\n');

        const migExec = stripComments(migBody);
        const rbExec = stripComments(rbBody);

        // 1. Both appointments_participant_select and referrals_participant_select must conditionally guard clinic_doctors with ELSE fallback
        assert.match(
            migExec,
            /IF\s+to_regclass\('public\.clinic_doctors'\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?CREATE\s+POLICY\s+"appointments_participant_select"[\s\S]*?ELSE[\s\S]*?CREATE\s+POLICY\s+"appointments_participant_select"/i
        );
        assert.match(
            migExec,
            /IF\s+to_regclass\('public\.clinic_doctors'\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?CREATE\s+POLICY\s+"referrals_participant_select"[\s\S]*?ELSE[\s\S]*?CREATE\s+POLICY\s+"referrals_participant_select"/i
        );

        // 2. Part B & Part D must guard all 3 optional tables with to_regclass() and never reference them in top-level unguarded DDL/DCL
        const optionalTables = ['clinic_doctors', 'doctor_favourite_doctors', 'verification_audit_logs'];
        for (const tbl of optionalTables) {
            const guardRe = new RegExp(`IF\\s+to_regclass\\('public\\.${tbl}'\\)\\s+IS\\s+NOT\\s+NULL\\s+THEN`, 'gi');
            const migGuards = migExec.match(guardRe) || [];
            const rbGuards = rbExec.match(guardRe) || [];
            assert.ok(migGuards.length >= 2, `Expected >=2 to_regclass guards for ${tbl} in Migration 09, found ${migGuards.length}`);
            assert.ok(rbGuards.length >= 2, `Expected >=2 to_regclass guards for ${tbl} in Rollback 09, found ${rbGuards.length}`);

            // Strip all DO $$ ... END $$; blocks and verify ZERO top-level references to optional tables remain
            const migTopLevel = migExec.replace(/DO\s+\$\$[\s\S]*?END\s+\$\$\s*;/gi, '');
            const rbTopLevel = rbExec.replace(/DO\s+\$\$[\s\S]*?END\s+\$\$\s*;/gi, '');
            assert.equal(
                new RegExp(`\\b${tbl}\\b`, 'i').test(migTopLevel),
                false,
                `Found unguarded top-level reference to ${tbl} in Migration 09`
            );
            assert.equal(
                new RegExp(`\\b${tbl}\\b`, 'i').test(rbTopLevel),
                false,
                `Found unguarded top-level reference to ${tbl} in Rollback 09`
            );
        }

        // 3. Rollback must guard appointment_status_history DROP POLICY and drop all dependent policies before DROP FUNCTION is_active_main_admin()
        assert.match(rbExec, /IF\s+to_regclass\('public\.appointment_status_history'\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+POLICY\s+IF\s+EXISTS\s+"appt_status_history_admin_select"/i);
        const dropPolicyPos = rbExec.lastIndexOf('DROP POLICY');
        const dropFnPos = rbExec.indexOf('DROP FUNCTION IF EXISTS public.is_active_main_admin()');
        assert.ok(dropPolicyPos > 0 && dropFnPos > dropPolicyPos, 'Rollback must drop all policies before dropping is_active_main_admin()');
    });
});
