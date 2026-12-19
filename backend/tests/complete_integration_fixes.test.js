/**
 * Regression Tests: Complete Application Data Fetching & Integration Fixes
 * Covers Doctor/Clinic roles (`clinic_manager`), Appointment & Clinic Referral pagination,
 * Fee self-visibility, METRICS_TABLE_COLUMNS + >1000 range batching, AuditLog schema fields,
 * Sub-Admin assignment name enrichment & coordinator role, and District counter keys.
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://mock.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'mock_anon_key_for_unit_tests';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'mock_service_key_for_unit_tests';
process.env.JWT_SECRET = 'test_complete_integration_jwt_secret_987';
process.env.REFRESH_SECRET = 'test_complete_integration_refresh_secret_987';

const supabaseConfig = require('../src/config/supabase');
const Schemas = require('../src/models/Schemas');
const {
    User,
    Dentist,
    Clinic,
    Appointment,
    Referral,
    District,
    SubAdminDistrict,
    SubAdminPermission,
    PatientAssignmentHistory,
    AuditLog,
} = Schemas;
const { isAdminVerifier } = require('../src/utils/certificateVerificationHelper');
const {
    METRICS_TABLE_COLUMNS,
    fetchAllTableRows,
    computeAdminDashboardMetrics,
} = require('../src/controllers/adminDashboardMetricsController');
const apiRoutes = require('../src/routes/api');

function requestJson(baseUrl, method, routePath, body = null, headers = {}) {
    return new Promise((resolve, reject) => {
        const payload = body ? JSON.stringify(body) : null;
        const req = http.request(`${baseUrl}${routePath}`, {
            method,
            headers: {
                ...(payload ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) } : {}),
                ...headers,
            },
        }, (res) => {
            let data = '';
            res.on('data', (c) => { data += c; });
            res.on('end', () => {
                let json = {};
                try {
                    json = data ? JSON.parse(data) : {};
                } catch (_) {
                    json = { raw: data };
                }
                resolve({ status: res.statusCode, body: json });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('Metrics column projection & >1000 row range pagination & verifier roles', async () => {
    assert.ok(METRICS_TABLE_COLUMNS.appointments.includes('date'));
    assert.ok(!METRICS_TABLE_COLUMNS.appointments.includes('appointment_date'));
    assert.ok(METRICS_TABLE_COLUMNS.clinics.includes('verification_status'));
    assert.ok(!METRICS_TABLE_COLUMNS.clinics.includes(', status,'));
    assert.ok(METRICS_TABLE_COLUMNS.referrals.includes('referred_patient_id'));
    assert.ok(METRICS_TABLE_COLUMNS.patient_assignment_history.includes('district_name'));

    // Verify >1000 rows batching via .range()
    const totalRows = Array.from({ length: 1250 }, (_, i) => ({
        id: `u-${i}`,
        role: 'Patient',
        status: i < 50 ? 'DELETED' : 'ACTIVE',
    }));
    let rangeCalls = 0;
    const mockClient = {
        from() {
            return {
                select() {
                    return {
                        range(from, to) {
                            rangeCalls++;
                            return Promise.resolve({ data: totalRows.slice(from, to + 1), error: null });
                        },
                    };
                },
            };
        },
    };
    const fetched = await fetchAllTableRows(mockClient, 'users');
    assert.strictEqual(rangeCalls, 2);
    assert.strictEqual(fetched.length, 1250);

    const metrics = computeAdminDashboardMetrics({ users: fetched });
    assert.strictEqual(metrics.patients, 1200);

    assert.strictEqual(isAdminVerifier({ user: { role: 'sub_admin' } }), true);
    assert.strictEqual(isAdminVerifier({ user: { role: 'coordinator' } }), true);
    assert.strictEqual(isAdminVerifier({ user: { role: 'district_coordinator' } }), true);
    assert.strictEqual(isAdminVerifier({ user: { role: 'Patient' } }), false);
});

test('Controller endpoints preserve pagination, clinic_manager, fee self-visibility, enrichment & audit keys', async (t) => {
    const db = {
        users: [
            { id: 'admin-1', name: 'Main Admin', email: 'admin@gs.in', role: 'ADMIN', status: 'ACTIVE' },
            { id: 'coord-1', name: 'Khammam Coord', email: 'coord@gs.in', role: 'coordinator', status: 'ACTIVE', district_id: 'dist-khm' },
            { id: 'pat-1', name: 'Ravi Patient', email: 'ravi@gs.in', role: 'Patient', status: 'ACTIVE', district_id: 'dist-khm', city: 'Khammam', pincode: '507001' },
            { id: 'doc-u1', name: 'Dr. Ananya', email: 'ananya@gs.in', role: 'Doctor', status: 'ACTIVE' },
            { id: 'cm-1', name: 'Clinic Mgr', email: 'mgr@gs.in', role: 'clinic_manager', status: 'ACTIVE', device_token: JSON.stringify({ phone: '9876543210' }) },
        ],
        dentists: [
            {
                id: 'doc-1',
                user_id: 'doc-u1',
                clinic_id: 'clin-1',
                name: 'Dr. Ananya',
                speciality: 'Endodontics',
                consultation_fee: '650',
                verification_status: 'APPROVED',
                availability_status: 'Available',
                district_id: 'dist-khm',
                users: { id: 'doc-u1', name: 'Dr. Ananya', status: 'ACTIVE' },
            },
        ],
        clinics: [
            {
                id: 'clin-1',
                user_id: 'cm-1',
                clinic_name: 'Khammam Dental Care',
                verification_status: 'APPROVED',
                verified: true,
                pricing: [{ service: 'Scaling', fee: '500' }],
                users: { id: 'cm-1', name: 'Clinic Mgr', status: 'ACTIVE', device_token: JSON.stringify({ phone: '9876543210' }) },
            },
        ],
        appointments: [
            { id: 'a1', patient_id: 'pat-1', dentist_id: 'doc-1', clinic_id: 'clin-1', date: '2026-12-10', time_slot: '10:00 AM', status: 'CONFIRMED', consultation_fee: '650' },
            { id: 'a2', patient_id: 'pat-1', dentist_id: 'doc-1', clinic_id: 'clin-1', date: '2026-12-11', time_slot: '11:00 AM', status: 'PENDING', consultation_fee: '650' },
            { id: 'a3', patient_id: 'pat-1', dentist_id: 'doc-1', clinic_id: 'clin-1', date: '2026-12-12', time_slot: '12:00 PM', status: 'PENDING', consultation_fee: '650' },
        ],
        referrals: [
            { id: 'ref-1', referrer_patient_id: 'cm-1', doctor_id: 'doc-1', clinic_id: 'clin-1', referred_patient_name: 'P1', status: 'Pending', created_at: '2026-12-10T10:00:00Z' },
            { id: 'ref-2', referrer_patient_id: 'cm-1', doctor_id: 'doc-1', clinic_id: 'clin-1', referred_patient_name: 'P2', status: 'Accepted', created_at: '2026-12-11T10:00:00Z' },
        ],
        districts: [{ id: 'dist-khm', name: 'Khammam', state: 'Telangana', is_active: true }],
        assignments: [
            { id: 'asg-1', patient_id: 'pat-1', doctor_id: 'doc-1', clinic_id: 'clin-1', assigned_by_user_id: 'coord-1', district_id: 'dist-khm', status: 'ASSIGNED', created_at: '2026-12-10T10:00:00Z' },
        ],
        auditPayloads: [],
    };

    const orig = {
        UserFind: User.find,
        UserFindById: User.findById,
        UserFindByIdAndUpdate: User.findByIdAndUpdate,
        DentistFind: Dentist.find,
        DentistFindById: Dentist.findById,
        DentistFindOne: Dentist.findOne,
        ClinicFind: Clinic.find,
        ClinicFindById: Clinic.findById,
        ClinicFindOne: Clinic.findOne,
        ApptFind: Appointment.find,
        RefFind: Referral.find,
        DistFind: District.find,
        SubAdminDistGet: SubAdminDistrict.getSubAdminsForDistrict,
        SubAdminDistPat: SubAdminDistrict.canSubAdminAccessPatientSync,
        SubAdminPermGet: SubAdminPermission.getPermissionsForUser,
        AssignHistGet: PatientAssignmentHistory.getHistory,
        AuditCreate: AuditLog.create,
        SupaFrom: supabaseConfig.supabaseAdmin.from,
    };

    t.after(() => {
        User.find = orig.UserFind;
        User.findById = orig.UserFindById;
        User.findByIdAndUpdate = orig.UserFindByIdAndUpdate;
        Dentist.find = orig.DentistFind;
        Dentist.findById = orig.DentistFindById;
        Dentist.findOne = orig.DentistFindOne;
        Clinic.find = orig.ClinicFind;
        Clinic.findById = orig.ClinicFindById;
        Clinic.findOne = orig.ClinicFindOne;
        Appointment.find = orig.ApptFind;
        Referral.find = orig.RefFind;
        District.find = orig.DistFind;
        SubAdminDistrict.getSubAdminsForDistrict = orig.SubAdminDistGet;
        SubAdminDistrict.canSubAdminAccessPatientSync = orig.SubAdminDistPat;
        SubAdminPermission.getPermissionsForUser = orig.SubAdminPermGet;
        PatientAssignmentHistory.getHistory = orig.AssignHistGet;
        AuditLog.create = orig.AuditCreate;
        supabaseConfig.supabaseAdmin.from = orig.SupaFrom;
    });

    User.find = async () => db.users.map((u) => ({ ...u }));
    User.findById = async (id) => {
        const u = db.users.find((x) => x.id === id);
        return u ? { ...u } : null;
    };
    User.findByIdAndUpdate = async (id, patch) => {
        const idx = db.users.findIndex((x) => x.id === id);
        if (idx < 0) return null;
        db.users[idx] = { ...db.users[idx], ...patch };
        return { ...db.users[idx] };
    };
    Dentist.find = async () => db.dentists.map((d) => ({ ...d }));
    Dentist.findById = async (id) => db.dentists.find((d) => d.id === id) || null;
    Dentist.findOne = async (q = {}) => db.dentists.find((d) => (q.user_id && d.user_id === q.user_id) || (q.id && d.id === q.id)) || null;
    Clinic.find = async () => db.clinics.map((c) => ({ ...c }));
    Clinic.findById = async (id) => db.clinics.find((c) => c.id === id) || null;
    Clinic.findOne = async (q = {}) => db.clinics.find((c) => (q.user_id && c.user_id === q.user_id) || (q.id && c.id === q.id)) || null;
    Appointment.find = async () => db.appointments.map((a) => ({ ...a }));
    Referral.find = async () => db.referrals.map((r) => ({ ...r }));
    District.find = async () => db.districts.map((d) => ({ ...d }));
    SubAdminDistrict.getSubAdminsForDistrict = async () => ['coord-1'];
    SubAdminDistrict.canSubAdminAccessPatientSync = (_dists, u) => ({ allowed: u?.district_id === 'dist-khm' || u?.pincode === '507001' });
    SubAdminPermission.getPermissionsForUser = async () => ['PATIENT_VIEW'];
    PatientAssignmentHistory.getHistory = async () => db.assignments.map((a) => ({ ...a }));
    AuditLog.create = async (entry) => {
        db.auditPayloads.push(entry);
        return { id: 'audit-1', ...entry };
    };
    supabaseConfig.supabaseAdmin.from = () => {
        const b = {
            select() { return b; },
            eq() { return b; },
            in() { return b; },
            order() { return b; },
            limit() { return b; },
            then(res, rej) { return Promise.resolve({ data: [], error: null }).then(res, rej); },
        };
        return b;
    };

    const app = express();
    app.use(express.json());
    app.use('/api/v1', apiRoutes);
    const server = http.createServer(app);
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    t.after(() => server.close());
    const baseUrl = `http://127.0.0.1:${server.address().port}/api/v1`;

    const tokAdmin = jwt.sign({ id: 'admin-1', role: 'ADMIN' }, process.env.JWT_SECRET, { expiresIn: '1h' });
    const tokPat = jwt.sign({ id: 'pat-1', role: 'Patient' }, process.env.JWT_SECRET, { expiresIn: '1h' });
    const tokDoc = jwt.sign({ id: 'doc-u1', role: 'Doctor' }, process.env.JWT_SECRET, { expiresIn: '1h' });
    const tokCm = jwt.sign({ id: 'cm-1', role: 'clinic_manager' }, process.env.JWT_SECRET, { expiresIn: '1h' });

    // 1. Appointments page=2 & limit=2 returns ONLY 3rd item (no duplicates) & fee visibility by role
    const p1Appt = await requestJson(baseUrl, 'GET', '/appointments?page=1&limit=2', null, { Authorization: `Bearer ${tokCm}` });
    const p2Appt = await requestJson(baseUrl, 'GET', '/appointments?page=2&limit=2', null, { Authorization: `Bearer ${tokCm}` });
    assert.strictEqual(p1Appt.status, 200);
    assert.strictEqual(p2Appt.status, 200);
    assert.strictEqual(p1Appt.body.appointments.length, 2);
    assert.strictEqual(p2Appt.body.appointments.length, 1);
    assert.strictEqual(p2Appt.body.appointments[0].id, 'a3');
    assert.strictEqual(p2Appt.body.pagination.page, 2);
    assert.strictEqual(p1Appt.body.appointments[0].consultationFee, '650');

    // Patient does NOT see consultationFee
    const patAppt = await requestJson(baseUrl, 'GET', '/appointments?page=1&limit=2', null, { Authorization: `Bearer ${tokPat}` });
    assert.strictEqual(patAppt.status, 200);
    assert.strictEqual(patAppt.body.appointments[0].consultationFee, undefined);

    // 2. Doctor self fee visibility on GET /doctors/:id & Patient stripped
    const docSelf = await requestJson(baseUrl, 'GET', '/doctors/doc-1', null, { Authorization: `Bearer ${tokDoc}` });
    assert.strictEqual(docSelf.status, 200);
    assert.strictEqual(docSelf.body.doctor.consultationFee, '650');
    const patDocView = await requestJson(baseUrl, 'GET', '/doctors/doc-1', null, { Authorization: `Bearer ${tokPat}` });
    assert.strictEqual(patDocView.status, 200);
    assert.strictEqual(patDocView.body.doctor.consultationFee, undefined);

    // 3. clinic_manager allowed on verification/my-status & referrals/clinic + pagination
    const cmVerif = await requestJson(baseUrl, 'GET', '/verification/my-status', null, { Authorization: `Bearer ${tokCm}` });
    assert.strictEqual(cmVerif.status, 200);
    assert.strictEqual(cmVerif.body.entityType, 'clinic');

    const cmRefs = await requestJson(baseUrl, 'GET', '/referrals/clinic?page=2&limit=1', null, { Authorization: `Bearer ${tokCm}` });
    assert.strictEqual(cmRefs.status, 200);
    assert.strictEqual(cmRefs.body.referrals.length, 1);
    assert.strictEqual(cmRefs.body.totalCount, 2);
    assert.strictEqual(cmRefs.body.pagination.page, 2);

    // 4. Coordinator included in getSubAdmins, enriched assignment history names, and district counters
    const subRes = await requestJson(baseUrl, 'GET', '/admin/sub-admins', null, { Authorization: `Bearer ${tokAdmin}` });
    assert.strictEqual(subRes.status, 200);
    assert.ok((subRes.body.subAdmins || []).some((s) => s.id === 'coord-1'));

    const histRes = await requestJson(baseUrl, 'GET', '/admin/sub-admins/coord-1/assignment-history', null, { Authorization: `Bearer ${tokAdmin}` });
    assert.strictEqual(histRes.status, 200);
    assert.strictEqual(histRes.body.assignments[0].patient_name, 'Ravi Patient');
    assert.strictEqual(histRes.body.assignments[0].dentist_name, 'Dr. Ananya');
    assert.strictEqual(histRes.body.assignments[0].clinic_name, 'Khammam Dental Care');

    const distRes = await requestJson(baseUrl, 'GET', '/admin/districts', null, { Authorization: `Bearer ${tokAdmin}` });
    assert.strictEqual(distRes.status, 200);
    assert.strictEqual(distRes.body.districts[0].assigned_sub_admins_count, 1);
    assert.strictEqual(distRes.body.districts[0].assigned_doctors_count, 1);
    assert.strictEqual(distRes.body.districts[0].assigned_patients_count, 1);

    // 5. AuditLog.create writes schema-aligned user_id/user_role/target_resource keys on doctor status update
    const statusUpd = await requestJson(baseUrl, 'PATCH', '/admin/doctors/doc-1/status', { status: 'SUSPENDED', reason: 'Review' }, { Authorization: `Bearer ${tokAdmin}` });
    assert.strictEqual(statusUpd.status, 200);
    assert.strictEqual(db.auditPayloads.length, 1);
    assert.strictEqual(db.auditPayloads[0].user_id, 'admin-1');
    assert.strictEqual(db.auditPayloads[0].target_resource, 'doc-1');
});
