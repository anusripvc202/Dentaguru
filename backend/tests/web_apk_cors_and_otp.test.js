const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');

const app = require('../src/app');
const Schemas = require('../src/models/Schemas');
const { otpStoreService } = require('../src/services/otpStoreService');

function createHttpRequester(server) {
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
            }
        }, (res) => {
            let raw = '';
            res.on('data', (chunk) => { raw += chunk; });
            res.on('end', () => {
                let json = {};
                try {
                    json = raw ? JSON.parse(raw) : {};
                } catch (_) {
                    json = { raw };
                }
                resolve({ status: res.statusCode, headers: res.headers, json });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

function evalOrigin(evaluator, origin) {
    return new Promise((resolve, reject) => {
        evaluator(origin, (err, allowed) => {
            if (err) return reject(err);
            resolve(allowed);
        });
    });
}

test('1. Staging environment detection works across NODE_ENV, APP_ENV, Render host, and staging Supabase URL', () => {
    assert.strictEqual(app.isStagingEnvironment({ NODE_ENV: 'staging' }), true);
    assert.strictEqual(app.isStagingEnvironment({ NODE_ENV: 'production', APP_ENV: 'staging' }), true);
    assert.strictEqual(
        app.isStagingEnvironment({
            NODE_ENV: 'production',
            RENDER_EXTERNAL_HOSTNAME: 'dentaguru-backend-test.onrender.com'
        }),
        true
    );
    assert.strictEqual(
        app.isStagingEnvironment({
            NODE_ENV: 'production',
            SUPABASE_URL: 'https://ojinzcdldwugpnxrnjcq.supabase.co'
        }),
        true
    );
    assert.strictEqual(
        app.isStagingEnvironment({
            NODE_ENV: 'production',
            RENDER_EXTERNAL_HOSTNAME: 'dentaguru-backend.onrender.com',
            SUPABASE_URL: 'https://fommrwxpqzkcktweosgp.supabase.co'
        }),
        false
    );
});

test('2. CORS origin evaluator allows configured web origins and staging loopback origins without wildcard + credentials', async () => {
    // Staging on Render even when Render sets NODE_ENV=production
    const stagingEvaluator = app.buildCorsOriginEvaluator({
        NODE_ENV: 'production',
        RENDER_EXTERNAL_HOSTNAME: 'dentaguru-backend-test.onrender.com',
        CORS_ORIGIN: 'https://staging-web.gshealth.in, *'
    });

    assert.strictEqual(typeof stagingEvaluator, 'function', 'Must never return wildcard "*" with credentials: true');
    assert.strictEqual(await evalOrigin(stagingEvaluator, undefined), true, 'Native mobile APK (no Origin) allowed');
    assert.strictEqual(await evalOrigin(stagingEvaluator, 'https://staging-web.gshealth.in'), true, 'Configured staging web origin allowed');
    assert.strictEqual(await evalOrigin(stagingEvaluator, 'http://localhost:5173'), true, 'localhost:5173 allowed in staging');
    assert.strictEqual(await evalOrigin(stagingEvaluator, 'http://127.0.0.1:5173'), true, '127.0.0.1:5173 allowed in staging');
    assert.strictEqual(await evalOrigin(stagingEvaluator, 'http://localhost:61432'), true, 'Flutter Chrome dynamic port allowed in staging');
    assert.strictEqual(await evalOrigin(stagingEvaluator, 'https://evil-attacker.example'), false, 'Untrusted third-party origin rejected');

    // Strict production mode rejects localhost and untrusted origins
    const prodEvaluator = app.buildCorsOriginEvaluator({
        NODE_ENV: 'production',
        RENDER_EXTERNAL_HOSTNAME: 'dentaguru-backend.onrender.com',
        SUPABASE_URL: 'https://fommrwxpqzkcktweosgp.supabase.co',
        CORS_ORIGIN: 'https://app.gshealth.in'
    });

    assert.strictEqual(await evalOrigin(prodEvaluator, undefined), true, 'Mobile APK allowed in prod');
    assert.strictEqual(await evalOrigin(prodEvaluator, 'https://app.gshealth.in'), true, 'Configured prod origin allowed');
    assert.strictEqual(await evalOrigin(prodEvaluator, 'http://localhost:5173'), false, 'Localhost rejected in strict production');
    assert.strictEqual(await evalOrigin(prodEvaluator, 'https://evil-attacker.example'), false, 'Untrusted origin rejected in prod');
});

test('3. Live Express OPTIONS preflight and OTP request/verify flow succeed from Chrome Origin for Patient, Doctor, Clinic, Admin, and Coordinator', async () => {
    const prevEnv = process.env.NODE_ENV;
    const prevMode = process.env.OTP_DELIVERY_MODE;
    const prevStagingKey = process.env.STAGING_OTP_ACCESS_KEY;
    const prevJwt = process.env.JWT_SECRET;
    const prevRefresh = process.env.REFRESH_SECRET;
    const prevSalt = process.env.OTP_SALT;

    const origFindByMobile = Schemas.User.findByMobile;
    const origFindOne = Schemas.User.findOne;
    const origFindById = Schemas.User.findById;
    const origUpdate = Schemas.User.findByIdAndUpdate;
    const origClinicFindOne = Schemas.Clinic.findOne;
    const origClinicFind = Schemas.Clinic.find;
    const origSupabaseClient = otpStoreService.supabaseClient;

    const usersFixture = [
        { id: 'u-patient-1', name: 'Test Patient', email: 'p@test.local', phone: '9111100001', role: 'patient', status: 'ACTIVE', refresh_tokens: [] },
        { id: 'u-doctor-1', name: 'Dr. Test Doctor', email: 'd@test.local', phone: '9111100002', role: 'doctor', status: 'ACTIVE', refresh_tokens: [] },
        { id: 'u-clinic-1', name: 'Test Clinic Manager', email: 'c@test.local', phone: '9111100003', role: 'clinic', status: 'ACTIVE', refresh_tokens: [] },
        { id: 'u-admin-1', name: 'Main Admin', email: 'a@test.local', phone: '9111100004', role: 'ADMIN', status: 'ACTIVE', refresh_tokens: [] },
        { id: 'u-coord-1', name: 'District Coordinator', email: 'co@test.local', phone: '9111100005', role: 'sub_admin', status: 'ACTIVE', assigned_district_ids: ['dist-01'], refresh_tokens: [] },
    ];

    const findMatchingUser = (mobile) => {
        const target = Schemas.canonicalPhone10(mobile);
        return usersFixture.find(u => Schemas.canonicalPhone10(u.phone) === target) || null;
    };

    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        process.env.NODE_ENV = 'staging';
        process.env.OTP_DELIVERY_MODE = 'on_screen';
        process.env.STAGING_OTP_ACCESS_KEY = 'staging-qa-key-web-apk-test';
        process.env.JWT_SECRET = 'test_jwt_secret_12345678901234567890';
        process.env.REFRESH_SECRET = 'test_refresh_secret_12345678901234567890';
        process.env.OTP_SALT = 'test_otp_salt_1234567890';
        const rpcChallenges = new Map();
        otpStoreService.supabaseClient = {
            rpc: async (fnName, params) => {
                if (fnName === 'request_otp_challenge') {
                    rpcChallenges.set(params.p_identifier, { hash: params.p_hashed_code, used: false });
                    return { data: { allowed: true, status: 200, requestCount: 1 }, error: null };
                }
                if (fnName === 'verify_otp_challenge') {
                    const entry = rpcChallenges.get(params.p_identifier);
                    if (!entry || entry.used || entry.hash !== params.p_incoming_hash) {
                        return { data: { valid: false, reason: 'INVALID_CODE', message: 'Invalid or expired OTP.' }, error: null };
                    }
                    entry.used = true;
                    return { data: { valid: true, reason: 'VERIFIED', message: 'Verified.' }, error: null };
                }
                return { data: { allowed: true }, error: null };
            }
        };

        Schemas.User.findByMobile = async (mobile) => findMatchingUser(mobile);
        Schemas.User.findOne = async (filter) => {
            if (filter && filter.phone) return findMatchingUser(filter.phone);
            if (filter && filter.email) return usersFixture.find(u => u.email === filter.email) || null;
            return null;
        };
        Schemas.User.findById = async (id) => usersFixture.find(u => u.id === id) || null;
        Schemas.User.findByIdAndUpdate = async (id, patch) => {
            const u = usersFixture.find(x => x.id === id);
            if (!u) return null;
            Object.assign(u, patch);
            return u;
        };
        Schemas.Clinic.findOne = async () => null;
        Schemas.Clinic.find = async () => [];

        const request = createHttpRequester(server);

        // 1. OPTIONS preflight from Chrome localhost:5173
        const preflightRes = await request('OPTIONS', '/api/v1/auth/otp/request', {
            Origin: 'http://localhost:5173',
            'Access-Control-Request-Method': 'POST',
            'Access-Control-Request-Headers': 'content-type,x-staging-otp-key,authorization'
        });
        assert.strictEqual(preflightRes.status, 204);
        assert.strictEqual(preflightRes.headers['access-control-allow-origin'], 'http://localhost:5173');
        assert.strictEqual(preflightRes.headers['access-control-allow-credentials'], 'true');
        assert.notStrictEqual(preflightRes.headers['access-control-allow-origin'], '*', 'Must not emit wildcard with credentials');

        // 2. OPTIONS preflight from untrusted third-party origin must NOT echo Allow-Origin
        const evilPreflight = await request('OPTIONS', '/api/v1/auth/otp/request', {
            Origin: 'https://evil-attacker.example',
            'Access-Control-Request-Method': 'POST'
        });
        assert.strictEqual(evilPreflight.headers['access-control-allow-origin'], undefined);

        // 3. Full OTP Request -> Verify flow for all 5 roles with Chrome Origin header
        const roleScenarios = [
            { phone: '9111100001', expectedRole: 'patient', origin: 'http://localhost:5173' },
            { phone: '9111100002', expectedRole: 'doctor', origin: 'http://127.0.0.1:5173' },
            { phone: '9111100003', expectedRole: 'clinic', origin: 'http://localhost:5173' },
            { phone: '9111100004', expectedRole: 'ADMIN', origin: 'http://localhost:5173' },
            { phone: '9111100005', expectedRole: 'sub_admin', origin: 'http://127.0.0.1:5173' },
        ];

        for (const scenario of roleScenarios) {
            const reqOtp = await request('POST', '/api/v1/auth/otp/request', {
                Origin: scenario.origin,
                'x-staging-otp-key': 'staging-qa-key-web-apk-test'
            }, { phone: scenario.phone });

            assert.strictEqual(reqOtp.status, 200, `OTP request failed for ${scenario.expectedRole}: ${JSON.stringify(reqOtp.json)}`);
            assert.strictEqual(reqOtp.headers['access-control-allow-origin'], scenario.origin);
            assert.strictEqual(reqOtp.headers['access-control-allow-credentials'], 'true');
            assert.strictEqual(reqOtp.json.success, true);
            assert.match(String(reqOtp.json.otp || ''), /^\d{6}$/, `Expected 6-digit on-screen OTP for ${scenario.expectedRole}`);

            const verifyOtp = await request('POST', '/api/v1/auth/otp/verify', {
                Origin: scenario.origin,
                'x-staging-otp-key': 'staging-qa-key-web-apk-test'
            }, { phone: scenario.phone, code: reqOtp.json.otp });

            assert.strictEqual(verifyOtp.status, 200, `OTP verify failed for ${scenario.expectedRole}: ${JSON.stringify(verifyOtp.json)}`);
            assert.strictEqual(verifyOtp.headers['access-control-allow-origin'], scenario.origin);
            assert.strictEqual(verifyOtp.json.success, true);
            assert.ok(verifyOtp.json.accessToken || verifyOtp.json.token, `Missing JWT access token for ${scenario.expectedRole}`);
            assert.strictEqual(
                String(verifyOtp.json.user.role).toLowerCase(),
                scenario.expectedRole.toLowerCase(),
                `Role mismatch for ${scenario.phone}`
            );
        }

        // 4. Native Mobile APK (no Origin header) OTP flow also works identically
        const apkOtp = await request('POST', '/api/v1/auth/otp/request', {
            'x-staging-otp-key': 'staging-qa-key-web-apk-test'
        }, { phone: '9111100001' });
        assert.strictEqual(apkOtp.status, 200);
        assert.strictEqual(apkOtp.json.success, true);
        const apkVerify = await request('POST', '/api/v1/auth/otp/verify', {
            'x-staging-otp-key': 'staging-qa-key-web-apk-test'
        }, { phone: '9111100001', code: apkOtp.json.otp });
        assert.strictEqual(apkVerify.status, 200);
        assert.strictEqual(apkVerify.json.success, true);
        assert.ok(apkVerify.json.accessToken || apkVerify.json.token);
    } finally {
        server.close();
        Schemas.User.findByMobile = origFindByMobile;
        Schemas.User.findOne = origFindOne;
        Schemas.User.findById = origFindById;
        Schemas.User.findByIdAndUpdate = origUpdate;
        Schemas.Clinic.findOne = origClinicFindOne;
        Schemas.Clinic.find = origClinicFind;
        otpStoreService.supabaseClient = origSupabaseClient;
        process.env.NODE_ENV = prevEnv;
        process.env.OTP_DELIVERY_MODE = prevMode;
        process.env.STAGING_OTP_ACCESS_KEY = prevStagingKey;
        process.env.JWT_SECRET = prevJwt;
        process.env.REFRESH_SECRET = prevRefresh;
        process.env.OTP_SALT = prevSalt;
    }
});
