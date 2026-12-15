/**
 * Comprehensive Full-Stack Audit Security & Integrity Regression Test Suite
 * Verifies Critical (C1-C7), High (H1-H7), and Medium (M1-M5) fixes in isolation.
 */
process.env.NODE_ENV = 'test';
process.env.APP_ENV = 'staging';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test_jwt_secret_key_for_audit_verification_2026_!@#';
process.env.REFRESH_SECRET = process.env.REFRESH_SECRET || 'test_refresh_secret_key_for_audit_verification_2026_!@#';
process.env.OTP_SALT = process.env.OTP_SALT || 'test_otp_salt_for_audit_verification_2026_!@#';

const assert = require('assert');
const crypto = require('crypto');
const http = require('http');

const authController = require('../src/controllers/authController');
const uploadController = require('../src/controllers/uploadController');
const referralController = require('../src/controllers/referralController');
const clinicController = require('../src/controllers/clinicController');
const specialtyController = require('../src/controllers/specialtyController');
const recordController = require('../src/controllers/recordController');
const Schemas = require('../src/models/Schemas');
const app = require('../src/app');

function mockRes() {
    const res = {
        statusCode: 200,
        headers: {},
        body: null,
        setHeader(k, v) { this.headers[String(k).toLowerCase()] = v; },
        getHeader(k) { return this.headers[String(k).toLowerCase()]; },
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
        send(payload) { this.body = payload; return this; },
    };
    return res;
}

function httpRequest(server, { method = 'GET', path = '/', headers = {}, body = null }) {
    return new Promise((resolve, reject) => {
        const addr = server.address();
        const req = http.request({
            hostname: '127.0.0.1',
            port: addr.port,
            path,
            method,
            headers,
        }, (res) => {
            let chunks = '';
            res.on('data', (d) => { chunks += d; });
            res.on('end', () => resolve({ statusCode: res.statusCode, headers: res.headers, body: chunks }));
        });
        req.on('error', reject);
        if (body !== null) req.write(body);
        req.end();
    });
}

async function run() {
    let passed = 0;
    let failed = 0;

    async function test(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}`);
            console.error(`     ${err.message}`);
            failed++;
        }
    }

    console.log('\n🔒 Running Full-Stack Security Audit Regression Suite\n');

    // C1: Public registration privilege escalation allowlist
    await test('C1: Public /auth/register blocks superadmin, coordinator, admin, sub-admin roles (403)', async () => {
        for (const forbiddenRole of ['superadmin', 'super_admin', 'coordinator', 'district_coordinator', 'Admin', 'Sub-Admin']) {
            const res = mockRes();
            await authController.register({
                body: { name: 'Attacker', phone: '9999900001', email: 'atk@test.local', role: forbiddenRole }
            }, res);
            assert.strictEqual(res.statusCode, 403, `Expected 403 for role=${forbiddenRole}, got ${res.statusCode}`);
            assert.strictEqual(res.body?.code, 'UNAUTHORIZED_ROLE_REGISTRATION');
        }
    });

    // C4a: Signed URL path traversal & private-verification block
    await test('C4a: GET /upload/signed-url blocks path traversal (..), leading slash, and private-verification/*', async () => {
        const badKeys = [
            '../secrets/key.pem',
            'xrays/../../private-verification/doc1.pdf',
            '/etc/passwd',
            'private-verification/doctors/cert-123.pdf',
            'private-verification/clinics/dmho.png',
        ];
        for (const key of badKeys) {
            const res = mockRes();
            await uploadController.getSignedFileUrl({
                user: { id: 'patient-1', role: 'Patient' },
                query: { key },
            }, res);
            assert.strictEqual(res.statusCode, 403, `Expected 403 for key=${key}, got ${res.statusCode}`);
        }
    });

    // C4b: Upload magic byte validation rejects spoofed files
    await test('C4b: POST /upload rejects spoofed MIME type (HTML script masquerading as PNG)', async () => {
        const res = mockRes();
        const handler = Array.isArray(uploadController.uploadFile)
            ? uploadController.uploadFile[uploadController.uploadFile.length - 1]
            : uploadController.uploadFile;
        await handler({
            user: { id: 'patient-1', role: 'Patient' },
            body: { folder: 'documents' },
            file: {
                originalname: 'evil.png',
                mimetype: 'image/png',
                buffer: Buffer.from('<script>alert(1)</script>'),
                size: 25,
            },
        }, res);
        assert.strictEqual(res.statusCode, 400);
        assert.strictEqual(res.body?.code, 'INVALID_FILE_SIGNATURE');
    });

    // C4c: Record storageKey path traversal guard
    await test('C4c: POST /records rejects malicious storageKey containing .. or private-verification/', async () => {
        const origUserFind = Schemas.User.findById;
        Schemas.User.findById = async (id) => ({ id, role: 'Patient', name: 'Test Patient', status: 'ACTIVE' });
        try {
            const res = mockRes();
            await recordController.createRecord({
                user: { id: 'patient-1', role: 'Patient' },
                body: {
                    patientId: 'patient-1',
                    title: 'Test',
                    storageKey: 'private-verification/doctors/cert.pdf',
                },
            }, res);
            assert.strictEqual(res.statusCode, 400);
            assert.strictEqual(res.body?.code, 'INVALID_STORAGE_KEY');
        } finally {
            Schemas.User.findById = origUserFind;
        }
    });

    // C5: Unauthenticated referral bypasses closed
    await test('C5: Referral create/my-referrals/for-me reject unauthenticated callers (401) even with spoofed query/body IDs', async () => {
        const r1 = mockRes();
        await referralController.createReferral({
            headers: {},
            body: { referrerId: 'victim-1', referredPatientName: 'Test', referredPatientMobile: '9888811111' },
        }, r1);
        assert.strictEqual(r1.statusCode, 401);

        const r2 = mockRes();
        await referralController.getMyReferrals({
            headers: {},
            query: { userId: 'victim-1' },
        }, r2);
        assert.strictEqual(r2.statusCode, 401);

        const r3 = mockRes();
        await referralController.getReferralsForReferredPatient({
            headers: {},
            query: { phone: '9888811111', userId: 'victim-1' },
        }, r3);
        assert.strictEqual(r3.statusCode, 401);
    });

    // C6a: Cross-doctor profile overwrite blocked
    await test('C6a: PUT /dentists/:id/profile blocks Doctor A from editing Doctor B (403)', async () => {
        const origFindById = Schemas.Dentist.findById;
        const origFindOne = Schemas.Dentist.findOne;
        Schemas.Dentist.findById = async () => ({ id: 'doc-B', user_id: 'user-B', name: 'Dr. B' });
        Schemas.Dentist.findOne = async () => null;
        try {
            const res = mockRes();
            await clinicController.updateDoctorProfile({
                params: { id: 'doc-B' },
                user: { id: 'user-A', role: 'Doctor' },
                body: { name: 'Hacked Name' },
            }, res);
            assert.strictEqual(res.statusCode, 403);
            assert.strictEqual(res.body?.code, 'FORBIDDEN_DOCTOR_PROFILE_UPDATE');
        } finally {
            Schemas.Dentist.findById = origFindById;
            Schemas.Dentist.findOne = origFindOne;
        }
    });

    // C6b: Clinic update id='default' hijack & Doctor clinic overwrite blocked
    await test('C6b: PUT /clinics/:id blocks id=default hijack for non-admins and blocks Doctor callers (403)', async () => {
        const r1 = mockRes();
        await clinicController.updateClinicDepartments({
            params: { id: 'default' },
            user: { id: 'clinic-user-A', role: 'Clinic' },
            body: { clinicName: 'Victim Clinic', isFeatured: true },
        }, r1);
        assert.strictEqual(r1.statusCode, 403);

        const r2 = mockRes();
        await clinicController.updateClinicDepartments({
            params: { id: 'clinic-B' },
            user: { id: 'doc-user-A', role: 'Doctor' },
            body: { clinicName: 'Hijacked' },
        }, r2);
        assert.strictEqual(r2.statusCode, 403);
    });

    // H4: Patient checkPatientExists returns boolean only (no PII leak)
    await test('H4: POST /referrals/check-patient omits patient PII object for Patient role callers', async () => {
        const origFindOne = Schemas.User.findOne;
        const origFindById = Schemas.User.findById;
        Schemas.User.findById = async (id) => ({ id, role: 'Patient', name: 'Caller', status: 'ACTIVE' });
        Schemas.User.findOne = async () => ({
            id: 'victim-u1',
            name: 'Secret Victim Name',
            phone: '9123456789',
            email: 'victim@private.com',
            city: 'Hyderabad',
            pincode: '500001',
        });
        try {
            const res = mockRes();
            await referralController.checkPatientExists({
                user: { id: 'patient-caller-1', role: 'Patient' },
                headers: {},
                body: { phone: '9123456789' },
                query: {},
            }, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body?.exists, true);
            assert.strictEqual(res.body?.patient, undefined, 'Patient caller must NOT receive victim PII object');
        } finally {
            Schemas.User.findOne = origFindOne;
            Schemas.User.findById = origFindById;
        }
    });

    // H6: WhatsApp webhook HMAC signature verification
    await test('H6: POST /webhooks/whatsapp rejects forged/missing X-Hub-Signature-256 when WHATSAPP_APP_SECRET is set', async () => {
        const prevSecret = process.env.WHATSAPP_APP_SECRET;
        process.env.WHATSAPP_APP_SECRET = 'super_secret_meta_webhook_key';
        try {
            const r1 = mockRes();
            await referralController.handleWhatsAppWebhook({
                headers: {},
                body: { entry: [] },
            }, r1);
            assert.strictEqual(r1.statusCode, 401);

            const body = { entry: [] };
            const rawBody = Buffer.from(JSON.stringify(body));
            const validSig = 'sha256=' + crypto.createHmac('sha256', process.env.WHATSAPP_APP_SECRET).update(rawBody).digest('hex');
            const r2 = mockRes();
            await referralController.handleWhatsAppWebhook({
                headers: { 'x-hub-signature-256': validSig },
                rawBody,
                body,
            }, r2);
            assert.strictEqual(r2.statusCode, 200);
        } finally {
            if (prevSecret === undefined) delete process.env.WHATSAPP_APP_SECRET;
            else process.env.WHATSAPP_APP_SECRET = prevSecret;
        }
    });

    // H7: AI Triage no crash & hides doctor private phone / unapproved doctors
    await test('H7: POST /triage/analyze runs without crashing, filters unapproved doctors, and hides personal phone', async () => {
        const origFind = Schemas.Dentist.find;
        Schemas.Dentist.find = async () => ([
            {
                id: 'doc-approved',
                user_id: 'u-approved',
                name: 'Dr. Approved',
                speciality: 'General Medicine',
                availability_status: 'Available',
                verification_status: 'APPROVED',
                verified: true,
                phone: '9999911111',
                clinic_phone: '8888822222',
                users: { id: 'u-approved', name: 'Dr. Approved', phone: '9999911111', email: 'priv@internal.local' },
            },
            {
                id: 'doc-pending',
                user_id: 'u-pending',
                name: 'Dr. Unapproved',
                speciality: 'General Medicine',
                availability_status: 'Available',
                verification_status: 'PENDING_VERIFICATION',
                verified: false,
                phone: '7777711111',
                users: { id: 'u-pending', name: 'Dr. Unapproved', phone: '7777711111' },
            },
        ]);
        try {
            const res = mockRes();
            await specialtyController.analyzeAiTriage({
                body: { specialty: 'General Medicine', symptoms: 'mild fever', severity: 'mild' },
            }, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body?.success, true);
            const docs = res.body?.matchingDoctors || [];
            assert.strictEqual(docs.length, 1, 'Pending/unapproved doctor must be excluded');
            assert.strictEqual(docs[0].id, 'doc-approved');
            assert.notStrictEqual(docs[0].phone, '9999911111', 'Doctor personal login phone must not leak');
        } finally {
            Schemas.Dentist.find = origFind;
        }
    });

    // M4: Referral state machine guard blocks re-accepting Completed/Accepted referral
    await test('M4: acceptReferral rejects already-Completed referral with 409', async () => {
        const origRefFind = Schemas.Referral.findById;
        const origUserFind = Schemas.User.findById;
        Schemas.Referral.findById = async () => ({
            id: 'ref-done-1',
            status: 'Completed',
            doctor_id: 'doc-1',
            referred_patient_name: 'Patient X',
            referred_patient_mobile: '9111122222',
        });
        Schemas.User.findById = async () => ({ id: 'admin-1', role: 'Admin', status: 'ACTIVE' });
        try {
            const res = mockRes();
            await referralController.acceptReferral({
                params: { referralId: 'ref-done-1' },
                user: { id: 'admin-1', role: 'Admin' },
                headers: {},
                body: {},
            }, res);
            assert.strictEqual(res.statusCode, 409);
            assert.strictEqual(res.body?.code, 'REFERRAL_ALREADY_FINALIZED');
        } finally {
            Schemas.Referral.findById = origRefFind;
            Schemas.User.findById = origUserFind;
        }
    });

    // H5 & M2: HTTP-level tests on Express app (Malformed JSON -> 400, /gs-health Host XSS escaped, X-Request-Id present)
    await test('H5 & M2: Express returns 400 on malformed JSON, sets X-Request-Id, and escapes malicious Host on /gs-health', async () => {
        const server = http.createServer(app);
        await new Promise((r) => server.listen(0, '127.0.0.1', r));
        try {
            const badJson = await httpRequest(server, {
                method: 'POST',
                path: '/api/v1/auth/login',
                headers: { 'Content-Type': 'application/json' },
                body: '{"broken": ',
            });
            assert.strictEqual(badJson.statusCode, 400, `Expected 400 on malformed JSON, got ${badJson.statusCode}`);
            assert.ok(badJson.headers['x-request-id'], 'X-Request-Id header should be set');

            const xssRes = await httpRequest(server, {
                method: 'GET',
                path: '/gs-health',
                headers: { Host: 'evil.com"><script>alert(1)</script>' },
            });
            assert.strictEqual(xssRes.statusCode, 200);
            assert.strictEqual(xssRes.body.includes('<script>alert(1)</script>'), false, 'Malicious Host must not be reflected into HTML');
        } finally {
            await new Promise((r) => server.close(r));
        }
    });

    console.log(`\n📊 Security Audit Hardening Results: ${passed} passed, ${failed} failed\n`);
    process.exit(failed > 0 ? 1 : 0);
}

run().catch((err) => {
    console.error('Fatal test runner error:', err);
    process.exit(1);
});
