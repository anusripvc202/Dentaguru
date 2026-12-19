const assert = require('assert');
const http = require('http');
const jwt = require('jsonwebtoken');
require('dotenv').config();

const app = require('../src/app');
const { getJwtSecret } = require('../src/config/secrets');
const { computeAdminDashboardMetrics } = require('../src/controllers/adminDashboardMetricsController');
const { supabaseAdmin } = require('../src/config/supabase');

async function run() {
    let passed = 0;
    const test = async (name, fn) => {
        try {
            await fn();
            passed++;
            console.log(`  PASS: ${name}`);
        } catch (err) {
            console.error(`  FAIL: ${name}`);
            console.error(err);
            process.exitCode = 1;
        }
    };

    console.log('Running Admin Dashboard Metrics Backend Tests...');

    await test('1. computeAdminDashboardMetrics computes exact counts without pagination caps', () => {
        const appointments = Array.from({ length: 245 }, (_, idx) => ({
            id: `a-${idx}`,
            patient_id: 'p1',
            status: idx < 100 ? 'PENDING' : idx < 200 ? 'COMPLETED' : idx < 230 ? 'CONFIRMED' : 'CANCELLED',
        }));

        const metrics = computeAdminDashboardMetrics({
            users: [
                { id: 'p1', role: 'Patient', status: 'ACTIVE' },
                { id: 'p2', role: 'patient', status: 'ACTIVE' },
                { id: 'p-del', role: 'Patient', is_deleted: true },
                { id: 'd-user-1', role: 'Doctor', status: 'ACTIVE' },
                { id: 'd-user-2', role: 'Dentist', status: 'ACTIVE' },
                { id: 'd-user-unlinked', role: 'Doctor', status: 'ACTIVE', verification_status: 'PENDING_VERIFICATION' },
                { id: 'sa-1', role: 'Sub-Admin', status: 'ACTIVE' },
                { id: 'sa-2', role: 'Coordinator', status: 'INACTIVE' },
                { id: 'adm-1', role: 'ADMIN', status: 'ACTIVE' },
            ],
            dentists: [
                { id: 'd1', user_id: 'd-user-1', verification_status: 'APPROVED' },
                { id: 'd2', user_id: 'd-user-2', verification_status: 'RESUBMITTED' },
            ],
            clinics: [
                { id: 'c1', clinic_name: 'Alpha', verification_status: 'APPROVED' },
                { id: 'c2', clinic_name: 'Beta', verification_status: 'PENDING_VERIFICATION' },
                { id: 'c-del', clinic_name: 'Deleted', deleted_at: '2026-01-01T00:00:00Z' },
            ],
            appointments,
            referrals: [
                { id: 'r1', status: 'Pending' },
                { id: 'r2', status: 'Accepted' },
                { id: 'r3', status: 'Completed' },
            ],
            problemRequests: [
                { id: 'pr1', status: 'SUBMITTED', suggested_dentist_id: null },
                { id: 'pr2', status: 'ADMIN_REVIEWED', suggested_dentist_id: '' },
                { id: 'pr3', status: 'DENTIST_ASSIGNED', suggested_dentist_id: 'd1' },
            ],
            districts: [{ id: 'dist-1' }, { id: 'dist-2' }],
            assignments: [{ id: 'asgn-1' }],
            isSubAdmin: false,
        });

        assert.strictEqual(metrics.patients, 2);
        assert.strictEqual(metrics.doctors, 3);
        assert.strictEqual(metrics.approvedDoctors, 1);
        assert.strictEqual(metrics.doctorsPendingVerification, 2);
        assert.strictEqual(metrics.activeDoctors, 3);
        assert.strictEqual(metrics.inactiveDoctors, 0);
        assert.strictEqual(metrics.availableDoctors, 3);
        assert.strictEqual(metrics.busyDoctors, 0);
        assert.strictEqual(metrics.unavailableDoctors, 0);
        assert.strictEqual(metrics.clinics, 2);
        assert.strictEqual(metrics.totalAppointments, 245);
        assert.strictEqual(metrics.pendingAppointments, 100);
        assert.strictEqual(metrics.completedAppointments, 100);
        assert.strictEqual(metrics.cancelledAppointments, 15);
        assert.strictEqual(metrics.totalReferrals, 3);
        assert.strictEqual(metrics.pendingReferrals, 1);
        assert.strictEqual(metrics.activeCoordinators, 1);
        assert.strictEqual(metrics.requestsAwaitingDoctor, 2);
        assert.strictEqual(metrics.districts, 2);
        assert.strictEqual(metrics.assignments, 1);
    });

    await test('1b. Canonical doctor count excludes duplicates, soft-deleted, and clinic-role accounts while counting doctor-owned clinics', () => {
        const metrics = computeAdminDashboardMetrics({
            users: [
                { id: 'u-doc-1', role: 'DOCTOR', status: 'ACTIVE' },
                { id: 'u-doc-2', role: 'Dentist', status: 'ACTIVE' },
                { id: 'u-doc-3', role: 'DOCTOR', status: 'INACTIVE' },
                { id: 'u-clinic-only', role: 'Clinic', status: 'ACTIVE' },
                { id: 'u-doc-del', role: 'DOCTOR', status: 'DELETED' },
            ],
            dentists: [
                { id: 'd1', user_id: 'u-doc-1', verification_status: 'APPROVED', availability_status: 'Available', status: 'ACTIVE' },
                { id: 'd1', user_id: 'u-doc-1', verification_status: 'APPROVED', availability_status: 'Available', status: 'ACTIVE' }, // duplicate id
                { id: 'd1-dup-uid', user_id: 'u-doc-1', verification_status: 'APPROVED', availability_status: 'Available', status: 'ACTIVE' }, // duplicate user_id
                { id: 'd2', user_id: 'u-doc-2', clinic_id: 'c1', verification_status: 'APPROVED', availability_status: 'Unavailable', status: 'ACTIVE' },
                { id: 'd3', user_id: 'u-doc-3', verification_status: 'PENDING_VERIFICATION', availability_status: 'Busy', status: 'INACTIVE' },
                { id: 'd-clinic-stray', user_id: 'u-clinic-only', verification_status: 'APPROVED', availability_status: 'Available', status: 'ACTIVE' },
                { id: 'd-del', user_id: 'u-doc-del', verification_status: 'APPROVED', availability_status: 'Available', status: 'ACTIVE' },
            ],
            clinics: [
                { id: 'c1', user_id: 'u-doc-2', clinic_name: 'Doctor Owned Clinic', verification_status: 'APPROVED' },
                { id: 'c2', user_id: 'u-clinic-only', clinic_name: 'Clinic Only Account', verification_status: 'APPROVED' },
            ],
            isSubAdmin: false,
        });

        assert.strictEqual(metrics.doctors, 3);
        assert.strictEqual(metrics.approvedDoctors, 2);
        assert.strictEqual(metrics.doctorsPendingVerification, 1);
        assert.strictEqual(metrics.activeDoctors, 2);
        assert.strictEqual(metrics.inactiveDoctors, 1);
        assert.strictEqual(metrics.availableDoctors, 1);
        assert.strictEqual(metrics.busyDoctors, 1);
        assert.strictEqual(metrics.unavailableDoctors, 1);
        assert.strictEqual(metrics.clinics, 2);
    });

    await test('2. Sub-Admin scope restricts activeCoordinators to null', () => {
        const metrics = computeAdminDashboardMetrics({
            users: [{ id: 'sa-1', role: 'Sub-Admin', status: 'ACTIVE' }],
            isSubAdmin: true,
            assignedDistricts: [{ id: 'dist-1', name: 'Hyderabad' }],
        });
        assert.strictEqual(metrics.activeCoordinators, null);
        assert.strictEqual(metrics.districts, 1);
    });

    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const baseUrl = `http://127.0.0.1:${server.address().port}/api/v1`;

    try {
        await test('3. GET /admin/dashboard-metrics rejects unauthenticated request with 401', async () => {
            const res = await fetch(`${baseUrl}/admin/dashboard-metrics`);
            assert.strictEqual(res.status, 401);
        });

        await test('4. GET /admin/dashboard-metrics rejects Patient and Doctor roles with 403', async () => {
            const { data: users } = await supabaseAdmin.from('users').select('id, role, email');
            const patient = (users || []).find((u) => String(u.role || '').toLowerCase() === 'patient');
            const doctor = (users || []).find((u) => ['doctor', 'dentist'].includes(String(u.role || '').toLowerCase()));
            assert(patient && doctor, 'Staging DB must have patient and doctor rows for RBAC test');

            for (const u of [patient, doctor]) {
                const tok = jwt.sign({ id: u.id, role: u.role, email: u.email }, getJwtSecret(), { expiresIn: '5m' });
                const res = await fetch(`${baseUrl}/admin/dashboard-metrics`, {
                    headers: { Authorization: `Bearer ${tok}` },
                });
                assert.strictEqual(res.status, 403, `Expected 403 for role ${u.role}, got ${res.status}`);
            }
        });

        await test('5. GET /admin/dashboard-metrics returns 500 on DB failure (never silent zeros)', async () => {
            const { data: users } = await supabaseAdmin.from('users').select('id, role, email');
            const admin = (users || []).find((u) => ['admin', 'primaryadmin', 'superadmin', 'super_admin'].includes(String(u.role || '').toLowerCase()));
            const tok = jwt.sign({ id: admin.id, role: admin.role, email: admin.email }, getJwtSecret(), { expiresIn: '5m' });

            app.locals.supabaseAdminOverride = {
                from: () => ({
                    select: async () => ({ data: null, error: { message: 'Simulated DB outage' } }),
                }),
            };
            try {
                const res = await fetch(`${baseUrl}/admin/dashboard-metrics`, {
                    headers: { Authorization: `Bearer ${tok}` },
                });
                const body = await res.json();
                assert.strictEqual(res.status, 500);
                assert.strictEqual(body.success, false);
                assert.strictEqual(body.metrics, undefined);
            } finally {
                delete app.locals.supabaseAdminOverride;
            }
        });

        await test('6. GET /admin/dashboard-metrics matches live Staging Supabase DB counts 1-to-1', async () => {
            const [usersRes, dentistsRes, clinicsRes, apptsRes, refsRes, reqsRes] = await Promise.all([
                supabaseAdmin.from('users').select('*'),
                supabaseAdmin.from('dentists').select('*'),
                supabaseAdmin.from('clinics').select('*'),
                supabaseAdmin.from('appointments').select('*'),
                supabaseAdmin.from('referrals').select('*'),
                supabaseAdmin.from('patient_problem_requests').select('*'),
            ]);
            const uRows = usersRes.data || [];
            const admin = uRows.find((u) => ['admin', 'primaryadmin', 'superadmin', 'super_admin'].includes(String(u.role || '').toLowerCase()));
            assert(admin, 'Staging DB must have a Main Admin user');

            const tok = jwt.sign({ id: admin.id, role: admin.role, email: admin.email }, getJwtSecret(), { expiresIn: '5m' });
            const res = await fetch(`${baseUrl}/admin/dashboard-metrics`, {
                headers: { Authorization: `Bearer ${tok}` },
            });
            assert.strictEqual(res.status, 200);
            assert(
                String(res.headers.get('cache-control') || '').toLowerCase().includes('no-store'),
                'Response must include Cache-Control: no-store'
            );
            const body = await res.json();
            assert.strictEqual(body.success, true);
            assert.strictEqual(body.scope, 'main_admin');

            const expected = computeAdminDashboardMetrics({
                users: uRows,
                dentists: dentistsRes.data || [],
                clinics: clinicsRes.data || [],
                appointments: apptsRes.data || [],
                referrals: refsRes.data || [],
                problemRequests: reqsRes.data || [],
            });

            assert.strictEqual(body.metrics.patients, expected.patients);
            assert.strictEqual(body.metrics.doctors, expected.doctors);
            assert.strictEqual(body.metrics.clinics, expected.clinics);
            assert.strictEqual(body.metrics.totalReferrals, expected.totalReferrals);
            assert.strictEqual(body.metrics.totalAppointments, expected.totalAppointments);
            assert.strictEqual(body.metrics.activeCoordinators, expected.activeCoordinators);
            assert.strictEqual(body.metrics.doctorsPendingVerification, expected.doctorsPendingVerification);
            assert.strictEqual(body.metrics.requestsAwaitingDoctor, expected.requestsAwaitingDoctor);
        });
    } finally {
        server.close();
    }

    console.log(`\nAdmin Dashboard Metrics Tests Completed: ${passed}/6 passed.`);
}

run();
