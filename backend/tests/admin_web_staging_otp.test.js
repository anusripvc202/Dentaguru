const assert = require('assert');

// Configure isolated Staging on-screen OTP test environment BEFORE loading modules
process.env.NODE_ENV = 'staging';
process.env.OTP_DELIVERY_MODE = 'on_screen';
process.env.STAGING_OTP_ACCESS_KEY = 'qa_staging_secret_key_for_unit_test_2026';
process.env.JWT_SECRET = 'staging_test_jwt_secret_key_at_least_32_chars_long';
process.env.REFRESH_SECRET = 'staging_test_refresh_secret_key_at_least_32_chars';
process.env.OTP_SALT = 'staging_test_otp_salt_value_at_least_32_chars';
process.env.SUPABASE_URL = 'https://ojinzcdldwugpnxrnjcq.supabase.co';
process.env.SUPABASE_ANON_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9qaW56Y2RsZHd1Z3BueHJuamNxIiwicm9sZSI6ImFub24ifQ.test';
process.env.SUPABASE_SERVICE_ROLE_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9qaW56Y2RsZHd1Z3BueHJuamNxIiwicm9sZSI6InNlcnZpY2Vfcm9sZSJ9.unit_test_dummy_sig';
process.env.ADMIN_PHONE = '9063663180';
process.env.CORS_ORIGIN = 'https://gshealth-admin-staging.onrender.com';

const { User } = require('../src/models/Schemas');
const { otpStoreService } = require('../src/services/otpStoreService');
const authController = require('../src/controllers/authController');

function createMockRes() {
    const res = {
        statusCode: 200,
        body: null,
        status(code) {
            this.statusCode = code;
            return this;
        },
        json(payload) {
            this.body = payload;
            return this;
        }
    };
    return res;
}

const MOCK_USERS = {
    '9063663180': {
        id: '11111111-1111-4111-8111-111111111111',
        name: 'Main Admin',
        phone: '+919063663180',
        role: 'ADMIN',
        status: 'ACTIVE',
    },
    '9000000002': {
        id: '22222222-2222-4222-8222-222222222222',
        name: 'Active Coordinator',
        phone: '+919000000002',
        role: 'Sub-Admin',
        status: 'ACTIVE',
    },
    '9000000003': {
        id: '33333333-3333-4333-8333-333333333333',
        name: 'Inactive Coordinator',
        phone: '+919000000003',
        role: 'Sub-Admin',
        status: 'DEACTIVATED',
    },
    '9000000004': {
        id: '44444444-4444-4444-8444-444444444444',
        name: 'Regular Patient',
        phone: '+919000000004',
        role: 'Patient',
        status: 'ACTIVE',
    },
    '9000000005': {
        id: '55555555-5555-4555-8555-555555555555',
        name: 'Dr. Priya',
        phone: '+919000000005',
        role: 'Doctor',
        status: 'ACTIVE',
    },
};

const origFindByMobile = User.findByMobile;
const origFindOne = User.findOne;
const origRequestAndStoreOtp = otpStoreService.requestAndStoreOtp;

const cooldownSeen = new Set();

async function runTests() {
    console.log('\n🧪 Running Admin Web Staging Runtime QA OTP Security Tests\n');
    let passed = 0;
    let failed = 0;

    User.findByMobile = async (raw) => {
        const digits = String(raw || '').replace(/\D/g, '').slice(-10);
        return MOCK_USERS[digits] || null;
    };
    User.findOne = async (query) => {
        const digits = String(query?.phone || '').replace(/\D/g, '').slice(-10);
        return MOCK_USERS[digits] || null;
    };
    otpStoreService.requestAndStoreOtp = async (phone, otp) => {
        const key = String(phone || '').replace(/\D/g, '').slice(-10);
        if (cooldownSeen.has(key)) {
            return { allowed: false, status: 429, message: 'Please wait 30 seconds before requesting a new OTP.' };
        }
        cooldownSeen.add(key);
        return { allowed: true, otp };
    };

    async function testCase(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}\n     ${err.message}`);
            failed++;
        }
    }

    try {
        await testCase('1. Missing x-staging-otp-key on Admin Web returns 403 STAGING_OTP_KEY_REQUIRED and no OTP', async () => {
            const req = {
                headers: { 'x-client-portal': 'admin_web' },
                body: { phone: '+919063663180', portal: 'admin_web' },
            };
            const res = createMockRes();
            await authController.requestOTP(req, res);
            assert.strictEqual(res.statusCode, 403);
            assert.strictEqual(res.body.success, false);
            assert.strictEqual(res.body.code, 'STAGING_OTP_KEY_REQUIRED');
            assert.strictEqual(res.body.otp, undefined);
        });

        await testCase('2. Invalid x-staging-otp-key on Admin Web returns 403 STAGING_OTP_KEY_REQUIRED', async () => {
            const req = {
                headers: {
                    'x-client-portal': 'admin_web',
                    'x-staging-otp-key': 'wrong_key_value_12345678',
                },
                body: { phone: '+919063663180', portal: 'admin_web' },
            };
            const res = createMockRes();
            await authController.requestOTP(req, res);
            assert.strictEqual(res.statusCode, 403);
            assert.strictEqual(res.body.code, 'STAGING_OTP_KEY_REQUIRED');
            assert.strictEqual(res.body.otp, undefined);
        });

        await testCase('3. Valid QA key + active Main Admin on Admin Web succeeds and enforces cooldown on immediate resend', async () => {
            const req = {
                headers: {
                    'x-client-portal': 'admin_web',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: { phone: '+919063663180', portal: 'admin_web' },
            };
            const res1 = createMockRes();
            await authController.requestOTP(req, res1);
            assert.strictEqual(res1.statusCode, 200);
            assert.strictEqual(res1.body.success, true);
            assert.strictEqual(res1.body.deliveryMode, 'on_screen');
            assert.strictEqual(res1.body.isAdmin, true);
            assert.ok(/^\d{6}$/.test(String(res1.body.otp)), 'Expected 6-digit OTP');

            // Immediate resend triggers 429 cooldown
            const res2 = createMockRes();
            await authController.requestOTP(req, res2);
            assert.strictEqual(res2.statusCode, 429);
            assert.strictEqual(res2.body.success, false);
            assert.strictEqual(res2.body.otp, undefined);
        });

        await testCase('4. Valid QA key + active Sub-Admin on Admin Web succeeds', async () => {
            const req = {
                headers: {
                    'x-client-portal': 'admin_web',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: { phone: '+919000000002', portal: 'admin_web' },
            };
            const res = createMockRes();
            await authController.requestOTP(req, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.strictEqual(res.body.isSubAdmin, true);
            assert.ok(/^\d{6}$/.test(String(res.body.otp)));
        });

        await testCase('5. Valid QA key + Patient, Doctor, or Deactivated Sub-Admin on Admin Web returns 403 ADMIN_WEB_ROLE_REQUIRED', async () => {
            for (const phone of ['+919000000004', '+919000000005', '+919000000003']) {
                const req = {
                    headers: {
                        'x-client-portal': 'admin_web',
                        'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                    },
                    body: { phone, portal: 'admin_web' },
                };
                const res = createMockRes();
                await authController.requestOTP(req, res);
                assert.strictEqual(res.statusCode, 403, `Expected 403 for ${phone}`);
                assert.strictEqual(res.body.code, 'ADMIN_WEB_ROLE_REQUIRED');
                assert.strictEqual(res.body.otp, undefined);
            }
        });

        await testCase('6. Mobile OTP request (without portal: admin_web) preserves Patient OTP flow untouched', async () => {
            const req = {
                headers: {
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: { phone: '+919000000004' },
            };
            const res = createMockRes();
            await authController.requestOTP(req, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.strictEqual(res.body.deliveryMode, 'on_screen');
            assert.ok(/^\d{6}$/.test(String(res.body.otp)));
        });

        await testCase('7. Server-side Staging Admin Web origin (gshealth-admin-staging.onrender.com) authorizes active Main Admin without browser QA key', async () => {
            cooldownSeen.delete('9063663180');
            const req = {
                headers: {
                    origin: 'https://gshealth-admin-staging.onrender.com',
                    'x-client-portal': 'admin_web',
                },
                body: { phone: '+919063663180', portal: 'admin_web' },
            };
            const res = createMockRes();
            await authController.requestOTP(req, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.strictEqual(res.body.deliveryMode, 'on_screen');
            assert.strictEqual(res.body.isAdmin, true);
            assert.ok(/^\d{6}$/.test(String(res.body.otp)), 'Expected 6-digit OTP');
        });

        await testCase('8. Server-side Staging Admin Web loopback origin (localhost:5174) authorizes active Sub-Admin without browser QA key', async () => {
            cooldownSeen.delete('9000000002');
            const req = {
                headers: {
                    origin: 'http://localhost:5174',
                    'x-client-portal': 'admin_web',
                },
                body: { phone: '+919000000002', portal: 'admin_web' },
            };
            const res = createMockRes();
            await authController.requestOTP(req, res);
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.strictEqual(res.body.deliveryMode, 'on_screen');
            assert.strictEqual(res.body.isSubAdmin, true);
            assert.ok(/^\d{6}$/.test(String(res.body.otp)));
        });

        await testCase('9. Trusted Admin Web origin STILL rejects Patient, Doctor, and Deactivated Sub-Admin with 403 ADMIN_WEB_ROLE_REQUIRED', async () => {
            for (const phone of ['+919000000004', '+919000000005', '+919000000003']) {
                const req = {
                    headers: {
                        origin: 'https://gshealth-admin-staging.onrender.com',
                        'x-client-portal': 'admin_web',
                    },
                    body: { phone, portal: 'admin_web' },
                };
                const res = createMockRes();
                await authController.requestOTP(req, res);
                assert.strictEqual(res.statusCode, 403, `Expected 403 for ${phone}`);
                assert.strictEqual(res.body.code, 'ADMIN_WEB_ROLE_REQUIRED');
                assert.strictEqual(res.body.otp, undefined);
            }
        });

        await testCase('10. Untrusted origin without QA key is rejected with 403 STAGING_OTP_KEY_REQUIRED even for active Admin', async () => {
            cooldownSeen.delete('9063663180');
            const req = {
                headers: {
                    origin: 'https://evil-attacker.example',
                    'x-client-portal': 'admin_web',
                },
                body: { phone: '+919063663180', portal: 'admin_web' },
            };
            const res = createMockRes();
            await authController.requestOTP(req, res);
            assert.strictEqual(res.statusCode, 403);
            assert.strictEqual(res.body.code, 'STAGING_OTP_KEY_REQUIRED');
            assert.strictEqual(res.body.otp, undefined);
        });

        await testCase('11. Mobile OTP request without QA key still returns 403 STAGING_OTP_KEY_REQUIRED even from allowed origin', async () => {
            const req = {
                headers: {
                    origin: 'https://gshealth-admin-staging.onrender.com',
                },
                body: { phone: '+919000000004' },
            };
            const res = createMockRes();
            await authController.requestOTP(req, res);
            assert.strictEqual(res.statusCode, 403);
            assert.strictEqual(res.body.code, 'STAGING_OTP_KEY_REQUIRED');
            assert.strictEqual(res.body.otp, undefined);
        });
    } finally {
        User.findByMobile = origFindByMobile;
        User.findOne = origFindOne;
        otpStoreService.requestAndStoreOtp = origRequestAndStoreOtp;
    }

    console.log(`\n📊 Results: ${passed} passed, ${failed} failed\n`);
    process.exit(failed > 0 ? 1 : 0);
}

runTests();
