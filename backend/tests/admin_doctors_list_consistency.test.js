/**
 * Backend Tests: Admin Doctors List Consistency & Visibility
 * Covers:
 * - Strictly authenticated GET /api/v1/admin/dentists (401/403 — never silently downgrades to Patient public list)
 * - Cache-Control: no-store, no-cache headers
 * - Both DOCTOR and Dentist role records (including user-only records & case variations)
 * - All verification statuses visible to Admin: Approved, Pending Verification, Rejected, Certificate Not Uploaded, plus Unavailable/OFF
 * - Patient / public caller on GET /api/v1/dentists ONLY sees Approved & Available doctors
 * - Deterministic sort order across repeated requests (no shuffling across app restarts)
 *
 * Run: node tests/admin_doctors_list_consistency.test.js
 */

process.env.NODE_ENV = 'test';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        headers: {},
        set(k, v) { this.headers[String(k).toLowerCase()] = v; return this; },
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
}

async function runTests() {
    let passed = 0;
    let failed = 0;

    async function test(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}\n     ${err.stack || err.message}`);
            failed++;
        }
    }

    const sampleUsers = [
        { id: 'u-doc-approved', name: 'Dr. Ananya Approved', role: 'DOCTOR', email: 'ananya@gshealth.test', phone: '9800000001', created_at: '2026-11-01T10:00:00.000Z' },
        { id: 'u-den-pending', name: 'Dr. Bharat Pending', role: 'Dentist', email: 'bharat@gshealth.test', phone: '9800000002', created_at: '2026-11-02T10:00:00.000Z' },
        { id: 'u-doc-rejected', name: 'Dr. Chitra Rejected', role: 'DOCTOR', email: 'chitra@gshealth.test', phone: '9800000003', created_at: '2026-11-03T10:00:00.000Z' },
        { id: 'u-den-nocert', name: 'Dr. Deepak NoCert', role: 'DENTIST', email: 'deepak@gshealth.test', phone: '9800000004', created_at: '2026-11-04T10:00:00.000Z' },
        { id: 'u-doc-useronly', name: 'Dr. Esha UserOnly', role: 'doctor', email: 'esha@gshealth.test', phone: '9800000005', created_at: '2026-11-05T10:00:00.000Z' },
        { id: 'u-doc-off', name: 'Dr. Farhan OffDuty', role: 'DOCTOR', email: 'farhan@gshealth.test', phone: '9800000006', created_at: '2026-11-06T10:00:00.000Z' },
    ];

    const sampleDentists = [
        {
            id: 'd-approved',
            user_id: 'u-doc-approved',
            name: 'Dr. Ananya Approved',
            speciality: 'Cardiology',
            email: 'ananya@gshealth.test',
            phone: '9800000001',
            availability_status: 'Available',
            verification_status: 'APPROVED',
            certificate_status: 'APPROVED',
            certificate_url: 'https://storage.test/cert-ananya.pdf',
            created_at: '2026-11-01T10:00:00.000Z',
            users: sampleUsers[0],
        },
        {
            id: 'd-pending',
            user_id: 'u-den-pending',
            name: 'Dr. Bharat Pending',
            speciality: 'Orthodontics',
            email: 'bharat@gshealth.test',
            phone: '9800000002',
            availability_status: 'Available',
            verification_status: 'PENDING_VERIFICATION',
            certificate_status: 'PENDING_VERIFICATION',
            certificate_url: 'https://storage.test/cert-bharat.pdf',
            created_at: '2026-11-02T10:00:00.000Z',
            users: sampleUsers[1],
        },
        {
            id: 'd-rejected',
            user_id: 'u-doc-rejected',
            name: 'Dr. Chitra Rejected',
            speciality: 'Dermatology',
            email: 'chitra@gshealth.test',
            phone: '9800000003',
            availability_status: 'Available',
            verification_status: 'REJECTED',
            certificate_status: 'REJECTED',
            certificate_url: 'https://storage.test/cert-chitra.pdf',
            created_at: '2026-11-03T10:00:00.000Z',
            users: sampleUsers[2],
        },
        {
            id: 'd-nocert',
            user_id: 'u-den-nocert',
            name: 'Dr. Deepak NoCert',
            speciality: 'General Dentistry',
            email: 'deepak@gshealth.test',
            phone: '9800000004',
            availability_status: 'Available',
            verification_status: 'PENDING_VERIFICATION',
            certificate_status: 'NOT_UPLOADED',
            certificate_url: '',
            created_at: '2026-11-04T10:00:00.000Z',
            users: sampleUsers[3],
        },
        {
            id: 'd-off',
            user_id: 'u-doc-off',
            name: 'Dr. Farhan OffDuty',
            speciality: 'Pediatrics',
            email: 'farhan@gshealth.test',
            phone: '9800000006',
            availability_status: 'Unavailable',
            verification_status: 'APPROVED',
            certificate_status: 'APPROVED',
            certificate_url: 'https://storage.test/cert-farhan.pdf',
            created_at: '2026-11-06T10:00:00.000Z',
            users: sampleUsers[5],
        },
    ];

    const origDentistFind = Schemas.Dentist.find;
    const origUserFind = Schemas.User.find;

    Schemas.Dentist.find = async () => sampleDentists.map((d) => ({ ...d }));
    Schemas.User.find = async (query) => {
        if (query && query.role && Array.isArray(query.role.$in)) {
            const allowed = new Set(query.role.$in.map((r) => String(r).toLowerCase()));
            return sampleUsers.filter((u) => allowed.has(String(u.role).toLowerCase()));
        }
        return sampleUsers;
    };

    console.log('\n🧪 Running Admin Doctors List Consistency & Visibility Backend Tests...\n');

    await test('1. getAdminDentists rejects unauthenticated caller with 401 (never silently falls back to Patient list)', async () => {
        const res = createMockRes();
        await clinicController.getAdminDentists({ user: null, query: {} }, res);
        assert.strictEqual(res.statusCode, 401);
        assert.strictEqual(res.body.code, 'AUTH_REQUIRED');
        assert.ok(String(res.headers['cache-control'] || '').includes('no-store'));
    });

    await test('2. getAdminDentists rejects Patient caller with 403', async () => {
        const res = createMockRes();
        await clinicController.getAdminDentists({ user: { id: 'pat-1', role: 'Patient' }, query: {} }, res);
        assert.strictEqual(res.statusCode, 403);
        assert.strictEqual(res.body.code, 'ADMIN_ROLE_REQUIRED');
    });

    let adminSnapshotIds = [];
    await test('3. Admin sees ALL DOCTOR + Dentist records across Approved, Pending, Rejected, Cert-Not-Uploaded & Unavailable', async () => {
        const res = createMockRes();
        await clinicController.getAdminDentists({ user: { id: 'admin-1', role: 'ADMIN' }, query: {} }, res);
        assert.strictEqual(res.statusCode, 200);
        assert.strictEqual(res.body.success, true);
        assert.strictEqual(res.body.isAdminView, true);
        assert.strictEqual(res.body.scope, 'admin_all');
        assert.ok(String(res.headers['cache-control'] || '').includes('no-store'));

        const ids = res.body.dentists.map((d) => d.id);
        adminSnapshotIds = ids;
        assert.strictEqual(ids.length, 6, `Expected all 6 doctors (got ${ids.length}: ${ids.join(', ')})`);
        assert.ok(ids.includes('d-approved'), 'Must include Approved DOCTOR');
        assert.ok(ids.includes('d-pending'), 'Must include Pending Verification Dentist');
        assert.ok(ids.includes('d-rejected'), 'Must include Rejected DOCTOR');
        assert.ok(ids.includes('d-nocert'), 'Must include Certificate Not Uploaded DENTIST');
        assert.ok(ids.includes('u-doc-useronly'), 'Must include user-only lowercase doctor');
        assert.ok(ids.includes('d-off'), 'Must include Unavailable/OFF doctor');
    });

    await test('4. Repeated Admin fetches produce identical deterministic ordering (no drift across restarts)', async () => {
        const res2 = createMockRes();
        await clinicController.getAdminDentists({ user: { id: 'admin-1', role: 'Admin' }, query: {} }, res2);
        assert.deepStrictEqual(res2.body.dentists.map((d) => d.id), adminSnapshotIds);
    });

    await test('5. Public/Patient GET /api/v1/dentists ONLY sees publicly Approved + Available doctors (never leaks Pending/Rejected/OFF)', async () => {
        const res = createMockRes();
        await clinicController.getAllDentists({ user: { id: 'pat-1', role: 'Patient' }, query: {} }, res);
        assert.strictEqual(res.statusCode, 200);
        assert.strictEqual(res.body.isAdminView, false);
        assert.strictEqual(res.body.scope, 'public_approved');
        const ids = res.body.dentists.map((d) => d.id);
        assert.deepStrictEqual(ids, ['d-approved']);
    });

    Schemas.Dentist.find = origDentistFind;
    Schemas.User.find = origUserFind;

    console.log(`\nResult: ${passed}/${passed + failed} passed`);
    if (failed > 0) process.exit(1);
}

runTests().catch((err) => {
    console.error(err);
    process.exit(1);
});
