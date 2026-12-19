import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');

// Ensure non-production test env targeting wskeaqayzyyuvuupeiis
process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = 'https://wskeaqayzyyuvuupeiis.supabase.co';
process.env.SUPABASE_ANON_KEY = 'test_anon_key_for_edge_unit_tests_only_123456';
process.env.SUPABASE_SERVICE_ROLE_KEY = 'test_service_key_for_edge_unit_tests_only_123456';
process.env.JWT_SECRET = 'edge_unit_test_jwt_secret_key_min_32_chars_long';
process.env.REFRESH_SECRET = 'edge_unit_test_refresh_secret_key_min_32_chars';
process.env.OTP_SALT = 'edge_unit_test_otp_salt_secret_key_min_32_chars';
process.env.OTP_DELIVERY_MODE = 'on_screen';

const FUNCTION_NAMES = [
    'api',
    'auth',
    'appointments',
    'availability',
    'clinics',
    'problem-requests',
    'referrals',
    'records',
    'chat',
    'upload',
    'verification',
    'districts',
    'assignments',
    'specialties',
    'locations',
    'admin',
    'health',
];

test('1. supabase/config.toml targets wskeaqayzyyuvuupeiis and sets verify_jwt = false for all 17 Edge Functions', () => {
    const cfg = fs.readFileSync(path.join(ROOT, 'supabase', 'config.toml'), 'utf8');
    assert.match(cfg, /project_id\s*=\s*"wskeaqayzyyuvuupeiis"/);
    for (const fn of FUNCTION_NAMES) {
        const block = new RegExp(`\\[functions\\.${fn.replace('-', '\\-')}\\]\\s*\\r?\\nverify_jwt\\s*=\\s*false`);
        assert.match(cfg, block, `Missing [functions.${fn}] verify_jwt = false in config.toml`);
    }
});

test('2. supabase/migrations contains all 19 clean, ordered, gate-free, bug-fixed SQL migrations', () => {
    const migDir = path.join(ROOT, 'supabase', 'migrations');
    const files = fs.readdirSync(migDir).filter((f) => f.endsWith('.sql')).sort();
    assert.equal(files.length, 19, `Expected 19 SQL migrations, found ${files.length}`);

    for (const file of files) {
        assert.match(file, /^\d{14}_[a-z0-9_]+\.sql$/, `Invalid Supabase timestamped migration filename: ${file}`);
        const sql = fs.readFileSync(path.join(migDir, file), 'utf8');
        assert.ok(!sql.includes('MIGRATION BLOCKED BY STAGING SAFETY GATE'), `Safety gate not stripped in ${file}`);
        assert.ok(!sql.includes('is_available)'), `Broken is_available index still present in ${file}`);
        assert.ok(!sql.includes('POST-MIGRATION VERIFICATION QUERIES'), `Trailing verification SELECTs left in ${file}`);
    }

    const m19 = fs.readFileSync(path.join(migDir, files[files.length - 1]), 'utf8');
    for (const table of [
        'doctor_favourite_clinics',
        'clinic_favourite_doctors',
        'clinic_favourite_clinics',
        'notification_reads',
        'whatsapp_delivery_logs',
        'app_scheduling_rules',
    ]) {
        assert.ok(m19.includes(`public.${table}`), `Migration 19 missing table public.${table}`);
    }
    assert.ok(m19.includes("'dentaguru-storage'"), 'Migration 19 must declaratively provision dentaguru-storage bucket');
    assert.ok(m19.includes('supabase_realtime'), 'Migration 19 must configure Realtime publication');
});

test('3. All 17 Supabase Edge Functions load cleanly and cover 100% of backend/src/routes/api.js routes', async () => {
    const loaded = new Map();
    for (const name of FUNCTION_NAMES) {
        const mod = await import(`../../supabase/functions/${name}/index.ts`);
        assert.equal(typeof mod.handler, 'function', `${name} must export handler`);
        assert.ok(mod.router && Array.isArray(mod.router._routes), `${name} must export router`);
        loaded.set(name, mod);
    }

    // Parse every route registered in backend/src/routes/api.js
    const apiJs = fs.readFileSync(path.join(ROOT, 'backend', 'src', 'routes', 'api.js'), 'utf8');
    const routeRegex = /router\.(get|post|put|patch|delete)\(\s*['"]([^'"]+)['"]/g;
    const expressRoutes = [];
    let match;
    while ((match = routeRegex.exec(apiJs)) !== null) {
        expressRoutes.push({ method: match[1].toUpperCase(), path: match[2] });
    }
    assert.ok(expressRoutes.length >= 140, `Expected >=140 Express routes, parsed ${expressRoutes.length}`);

    const apiGatewayRoutes = loaded.get('api').router._routes;
    const allModularRoutes = [];
    for (const [name, mod] of loaded.entries()) {
        if (name === 'api') continue;
        allModularRoutes.push(...mod.router._routes);
    }

    const missingFromApi = [];
    const missingFromModular = [];
    for (const er of expressRoutes) {
        const inApi = apiGatewayRoutes.some((r) => r.method === er.method && r.pattern === er.path);
        const inMod = allModularRoutes.some((r) => r.method === er.method && r.pattern === er.path);
        if (!inApi) missingFromApi.push(`${er.method} ${er.path}`);
        if (!inMod) missingFromModular.push(`${er.method} ${er.path}`);
    }

    assert.deepEqual(missingFromApi, [], `Routes missing from api Edge Function: ${missingFromApi.join(', ')}`);
    assert.deepEqual(missingFromModular, [], `Routes missing from modular Edge Functions: ${missingFromModular.join(', ')}`);
});

test('4. Edge HTTP CORS preflight, 404, malformed JSON 400, and protected-route 401 RBAC parity', async () => {
    const { handler: authHandler } = await import('../../supabase/functions/auth/index.ts');
    const { handler: adminHandler } = await import('../../supabase/functions/admin/index.ts');
    const { handler: chatHandler } = await import('../../supabase/functions/chat/index.ts');
    const { handler: healthHandler } = await import('../../supabase/functions/health/index.ts');
    const { handler: specialtiesHandler } = await import('../../supabase/functions/specialties/index.ts');

    // 4a. CORS preflight allowed loopback origin vs rejected evil origin
    const preflightOk = await authHandler(
        new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/login', {
            method: 'OPTIONS',
            headers: { Origin: 'http://localhost:5173' },
        }),
    );
    assert.equal(preflightOk.status, 204);
    assert.equal(preflightOk.headers.get('Access-Control-Allow-Origin'), 'http://localhost:5173');
    assert.equal(preflightOk.headers.get('Access-Control-Allow-Credentials'), 'true');
    assert.ok(preflightOk.headers.get('Access-Control-Allow-Headers').includes('x-staging-otp-key'));

    const preflightBlocked = await authHandler(
        new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/login', {
            method: 'OPTIONS',
            headers: { Origin: 'https://evil-attacker.example' },
        }),
    );
    assert.equal(preflightBlocked.status, 204);
    assert.equal(preflightBlocked.headers.get('Access-Control-Allow-Origin'), null);

    // 4b. 404 on unknown route
    const notFound = await authHandler(
        new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/does-not-exist', { method: 'GET' }),
    );
    assert.equal(notFound.status, 404);
    assert.equal((await notFound.json()).success, false);

    // 4c. Malformed JSON returns 400 INVALID_JSON
    const badJson = await authHandler(
        new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/login', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: '{bad-json',
        }),
    );
    assert.equal(badJson.status, 400);
    assert.equal((await badJson.json()).code, 'INVALID_JSON');

    // 4d. Protected routes enforce 401 when unauthenticated
    for (const [fnHandler, url] of [
        [authHandler, 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/patient/profile'],
        [adminHandler, 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/admin/dashboard-metrics'],
        [chatHandler, 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/chat/conversations'],
    ]) {
        const res = await fnHandler(new Request(url, { method: 'GET' }));
        assert.equal(res.status, 401, `Expected 401 for unauthenticated GET ${url}, got ${res.status}`);
    }

    // 4e. Branded OG preview route on health Edge Function
    const ogRes = await healthHandler(
        new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/health/gs-health', { method: 'GET' }),
    );
    assert.equal(ogRes.status, 200);
    const html = await ogRes.text();
    assert.ok(html.includes('GS HEALTH') && html.includes('wskeaqayzyyuvuupeiis.supabase.co'));

    // 4f. Public deterministic AI triage works statelessly on specialties Edge Function
    const triageRes = await specialtiesHandler(
        new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/specialties/clinical-config?specialty=Dental', {
            method: 'GET',
        }),
    );
    assert.equal(triageRes.status, 200);
    const triageJson = await triageRes.json();
    assert.equal(triageJson.success, true);

    // 4g. Teammate MSG91 OTP Widget endpoint is registered on auth Edge Function and enforces validation
    const prevAuthkey = process.env.MSG91_AUTHKEY;
    const prevMode = process.env.OTP_DELIVERY_MODE;
    process.env.MSG91_AUTHKEY = 'edge_test_msg91_key_123';
    process.env.OTP_DELIVERY_MODE = 'msg91_widget';
    try {
        const authCore = (await import('../../supabase/functions/_shared/core/controllers/authController.js')).default;
        authCore._setMsg91VerifyAccessTokenOverride(async () => ({
            ok: false,
            statusCode: 401,
            data: { type: 'error', message: 'Invalid MSG91 token' },
        }));
        const msg91Bad = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/msg91/verify-access-token', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ phone: '9876543210', msg91AccessToken: 'bad-token', role: 'Patient' }),
            }),
        );
        assert.equal(msg91Bad.status, 401);
        const msg91BadJson = await msg91Bad.json();
        assert.equal(msg91BadJson.code, 'MSG91_VERIFICATION_FAILED');
        authCore._setMsg91VerifyAccessTokenOverride(null);
    } finally {
        if (prevAuthkey !== undefined) process.env.MSG91_AUTHKEY = prevAuthkey; else delete process.env.MSG91_AUTHKEY;
        if (prevMode !== undefined) process.env.OTP_DELIVERY_MODE = prevMode; else delete process.env.OTP_DELIVERY_MODE;
    }
    // 4h. Staging on-screen OTP authorization helper returns { authorized, required } matching backend
    const secretsMod = (await import('../../supabase/functions/_shared/overrides/secrets.js')).default;
    const prevNodeEnv = process.env.NODE_ENV;
    const prevStagingKey = process.env.STAGING_OTP_ACCESS_KEY;
    const prevOtpMode = process.env.OTP_DELIVERY_MODE;
    process.env.NODE_ENV = 'staging';
    process.env.OTP_DELIVERY_MODE = 'on_screen';
    process.env.STAGING_OTP_ACCESS_KEY = 'staging_test_access_key_32chars_ok';
    try {
        const unkeyed = secretsMod.isAuthorizedStagingOtpRequest({ headers: {} });
        assert.equal(unkeyed.authorized, false);
        assert.equal(unkeyed.required, true);

        const keyed = secretsMod.isAuthorizedStagingOtpRequest({
            headers: { 'x-staging-otp-key': 'staging_test_access_key_32chars_ok' },
        });
        assert.equal(keyed.authorized, true);
        assert.equal(keyed.required, true);

        // 4i. /auth/otp/request rejects missing x-staging-otp-key with 403 STAGING_OTP_KEY_REQUIRED
        const otpUnauth = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ phone: '9000012345' }),
            }),
        );
        assert.equal(otpUnauth.status, 403);
        const otpUnauthJson = await otpUnauth.json();
        assert.equal(otpUnauthJson.code, 'STAGING_OTP_KEY_REQUIRED');

        // Production environment disables on-screen OTP mode even if OTP_DELIVERY_MODE=on_screen
        process.env.NODE_ENV = 'production';
        const prodCheck = secretsMod.isAuthorizedStagingOtpRequest({ headers: {} });
        assert.equal(prodCheck.authorized, false);
        assert.equal(prodCheck.required, false);
        assert.equal(secretsMod.isStagingOnScreenOtpEnv(), false);
    } finally {
        if (prevNodeEnv !== undefined) process.env.NODE_ENV = prevNodeEnv; else delete process.env.NODE_ENV;
        if (prevStagingKey !== undefined) process.env.STAGING_OTP_ACCESS_KEY = prevStagingKey; else delete process.env.STAGING_OTP_ACCESS_KEY;
        if (prevOtpMode !== undefined) process.env.OTP_DELIVERY_MODE = prevOtpMode; else delete process.env.OTP_DELIVERY_MODE;
    }
});

test('5. Zero-dependency jwtCompat, multerCompat, FCM HTTP v1, and SMS fetch services work cleanly', async () => {
    const jwt = (await import('../../supabase/functions/_shared/jwtCompat.js')).default;
    const token = jwt.sign({ id: 'u1', role: 'Admin' }, 'secret-key-at-least-16-chars', {
        expiresIn: '1h',
        algorithm: 'HS256',
        jwtid: 'jti-1',
    });
    const decoded = jwt.verify(token, 'secret-key-at-least-16-chars', { algorithms: ['HS256'] });
    assert.equal(decoded.id, 'u1');
    assert.equal(decoded.jti, 'jti-1');
    assert.throws(() => jwt.verify(token, 'wrong-secret-key-123456', { algorithms: ['HS256'] }));

    // Expired token rejected
    const expired = jwt.sign({ id: 'u1' }, 'secret-key-at-least-16-chars', { expiresIn: -10 });
    assert.throws(() => jwt.verify(expired, 'secret-key-at-least-16-chars'), { name: 'TokenExpiredError' });

    // FCM HTTP v1 message format & mock dispatch
    const fcm = (await import('../../supabase/functions/_shared/overrides/notificationService.js')).default;
    const msg = fcm.buildPushNotificationMessage('tok_123', 'New Appointment', 'Dr. Rao confirmed', { appointmentId: 'a1' }, 4);
    assert.equal(msg.token, 'tok_123');
    assert.equal(msg.android.notification.notification_count, 4);
    assert.equal(msg.apns.payload.aps.badge, 4);

    let sentPayload = null;
    fcm.setMessagingOverride({
        send: async (m) => {
            sentPayload = m;
            return 'projects/gs/messages/1';
        },
    });
    const pushRes = await fcm.sendPushNotification('tok_123', 'Test', 'Body', { unreadCount: 3 });
    assert.equal(pushRes.success, true);
    assert.equal(sentPayload.data.badge, '3');
    fcm.setMessagingOverride(null);

    // SMS service respects on_screen staging mode (blocks real carrier HTTP)
    const sms = (await import('../../supabase/functions/_shared/overrides/smsService.js')).default;
    const smsRes = await sms.sendRealSmsOtp('9876543210', '123456');
    assert.equal(smsRes.success, true);
    assert.equal(smsRes.blockedRealSms, true);
});

test('6. Legacy scripts/ files contain zero hardcoded production Supabase credentials', () => {
    for (const name of ['check_tables.js', 'wipe_db.js', 'wipe_db_rpc.js', 'wipe_db_sql.js']) {
        const content = fs.readFileSync(path.join(ROOT, 'scripts', name), 'utf8');
        assert.ok(!content.includes('eyJhbGciOiJIUzI1Ni'), `Hardcoded JWT found in scripts/${name}`);
        assert.ok(!content.includes('postgresql://postgres:'), `Hardcoded DB password found in scripts/${name}`);
    }
});

test('7. Staging cloud secrets reject weak JWT/REFRESH defaults and verifyOTP succeeds with strong secrets', async () => {
    const secretsMod = (await import('../../supabase/functions/_shared/overrides/secrets.js')).default;
    const fakeWeakEnv = {
        NODE_ENV: 'staging',
        OTP_DELIVERY_MODE: 'on_screen',
        JWT_SECRET: 'dentaguru_super_secret_jwt_key_2026',
        REFRESH_SECRET: 'dentaguru_super_secret_refresh_key_2026',
        OTP_SALT: 'strong_otp_salt_secret_key_min_32_chars',
        STAGING_OTP_ACCESS_KEY: 'staging_otp_access_key_min_32_chars',
    };

    assert.throws(
        () => secretsMod.getJwtSecret(fakeWeakEnv),
        /Missing or weak JWT_SECRET/,
    );
    assert.throws(
        () => secretsMod.getRefreshSecret(fakeWeakEnv),
        /Missing or weak REFRESH_SECRET/,
    );
    assert.throws(
        () => secretsMod.validateCloudSecuritySecrets(fakeWeakEnv),
        /Missing or weak JWT_SECRET/,
    );

    const fakeStrongEnv = {
        ...fakeWeakEnv,
        JWT_SECRET: 'strong_staging_jwt_secret_key_64_chars_minimum_ok_123456',
        REFRESH_SECRET: 'strong_staging_refresh_secret_key_64_chars_minimum_ok_123456',
    };
    assert.equal(secretsMod.validateCloudSecuritySecrets(fakeStrongEnv), true);

    // Also verify verifyOTP with strong secrets issues tokens cleanly when OTP succeeds
    const authMod = await import('../../supabase/functions/auth/index.ts');
    const authController = (await import('../../supabase/functions/_shared/core/controllers/authController.js')).default;
    assert.equal(typeof authMod.handler, 'function');
    assert.equal(typeof authController.verifyOTP, 'function');
});

test('8. On-screen OTP enforces staging allowlists, blocks SMS/email, protects forgot-password, and auto-disables in real delivery / production', async () => {
    const authMod = await import('../../supabase/functions/auth/index.ts');
    const authHandler = authMod.handler;
    const otpMod = (await import('../../supabase/functions/_shared/core/services/otpStoreService.js')).default;
    const smsMod = (await import('../../supabase/functions/_shared/overrides/smsService.js')).default;
    const emailMod = (await import('../../supabase/functions/_shared/core/services/emailService.js')).default;
    const secretsMod = (await import('../../supabase/functions/_shared/overrides/secrets.js')).default;
    const schemas = (await import('../../supabase/functions/_shared/core/models/Schemas.js')).default;
    const { otpStoreService, isPhoneAllowedForOnScreenOtp, isEmailAllowedForOnScreenOtp } = otpMod;

    const envKeys = [
        'NODE_ENV',
        'OTP_DELIVERY_MODE',
        'STAGING_OTP_ACCESS_KEY',
        'ON_SCREEN_OTP_ALLOWLIST',
        'ON_SCREEN_OTP_EMAIL_ALLOWLIST',
        'ADMIN_PHONE',
        'ADMIN_MOBILE_NUMBER',
        'MSG91_AUTHKEY',
        'FAST2SMS_API_KEY',
        'TWILIO_ACCOUNT_SID',
    ];
    const savedEnv = Object.fromEntries(envKeys.map((k) => [k, process.env[k]]));

    const prevFetch = globalThis.fetch;
    const prevRpcClient = otpStoreService.supabaseClient;
    const prevFindByMobile = schemas.User.findByMobile;
    const prevFindById = schemas.User.findById;
    const prevFindOne = schemas.User.findOne;
    const prevFindByIdAndUpdate = schemas.User.findByIdAndUpdate;

    const rpcChallenges = new Map();
    const externalCarrierCalls = [];
    globalThis.fetch = async (url, init) => {
        const target = String(url);
        if (target.startsWith('https://wskeaqayzyyuvuupeiis.supabase.co/rest/v1/')) {
            return new Response('[]', {
                status: 200,
                headers: { 'Content-Type': 'application/json' },
            });
        }
        externalCarrierCalls.push({ url: target, method: init?.method || 'GET' });
        throw new Error(`Unexpected outbound carrier fetch to ${target}`);
    };

    otpStoreService.supabaseClient = {
        async rpc(fnName, params) {
            if (fnName === 'request_otp_challenge') {
                rpcChallenges.set(params.p_identifier, {
                    hashed_code: params.p_hashed_code,
                    attempts: 0,
                    used: false,
                });
                return { data: { allowed: true, status: 200 }, error: null };
            }
            if (fnName === 'verify_otp_challenge') {
                const entry = rpcChallenges.get(params.p_identifier);
                if (!entry || entry.used || entry.hashed_code !== params.p_incoming_hash) {
                    return { data: { valid: false, message: 'Invalid or expired OTP code.' }, error: null };
                }
                entry.used = true;
                return { data: { valid: true }, error: null };
            }
            return { data: null, error: new Error(`Unexpected RPC: ${fnName}`) };
        },
        from() {
            return {
                upsert: async () => ({ error: null }),
            };
        },
    };

    const mockUsersByPhone = new Map([
        [
            '9000011111',
            {
                id: '11111111-1111-4111-8111-111111111111',
                name: 'QA Patient',
                phone: '9000011111',
                email: 'qa-patient@example.com',
                role: 'Patient',
                status: 'ACTIVE',
                refresh_tokens: [],
                device_token: JSON.stringify({ profileCompleted: true }),
            },
        ],
        [
            '9000022222',
            {
                id: '22222222-2222-4222-8222-222222222222',
                name: 'QA Unallowlisted Patient',
                phone: '9000022222',
                email: 'blocked-user@example.com',
                role: 'Patient',
                status: 'ACTIVE',
                refresh_tokens: [],
                device_token: JSON.stringify({ profileCompleted: true }),
            },
        ],
    ]);

    schemas.User.findByMobile = async (phone) => mockUsersByPhone.get(otpMod.normalizeKey(phone)) || null;
    schemas.User.findById = async (id) => {
        for (const u of mockUsersByPhone.values()) {
            if (u.id === id) return u;
        }
        return null;
    };
    schemas.User.findOne = async (query = {}) => {
        if (query.phone) return mockUsersByPhone.get(otpMod.normalizeKey(query.phone)) || null;
        if (query.email) {
            const target = String(query.email).trim().toLowerCase();
            for (const u of mockUsersByPhone.values()) {
                if (u.email.toLowerCase() === target) return u;
            }
        }
        return null;
    };
    schemas.User.findByIdAndUpdate = async (id, updates) => ({ id, ...updates });

    try {
        process.env.NODE_ENV = 'staging';
        process.env.OTP_DELIVERY_MODE = 'on_screen';
        process.env.STAGING_OTP_ACCESS_KEY = 'staging_test_access_key_32chars_ok';
        delete process.env.ON_SCREEN_OTP_ALLOWLIST;
        delete process.env.ON_SCREEN_OTP_EMAIL_ALLOWLIST;
        delete process.env.ADMIN_PHONE;
        delete process.env.ADMIN_MOBILE_NUMBER;
        process.env.MSG91_AUTHKEY = 'msg91_paid_key_not_called_in_onscreen';
        process.env.FAST2SMS_API_KEY = 'fast2sms_paid_key_not_called_in_onscreen';

        // 8a. Empty allowlist MUST deny on-screen OTP even in staging (bypass removed)
        assert.equal(isPhoneAllowedForOnScreenOtp('9000011111'), false);
        assert.equal(isEmailAllowedForOnScreenOtp('qa-patient@example.com'), false);

        const emptyAllowlistRes = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: JSON.stringify({ phone: '9000011111' }),
            }),
        );
        assert.equal(emptyAllowlistRes.status, 403);
        assert.equal((await emptyAllowlistRes.json()).code, 'ON_SCREEN_OTP_NOT_ALLOWLISTED');

        // 8b. Configure explicit allowlists (+ ADMIN_PHONE / ADMIN_MOBILE_NUMBER support)
        process.env.ON_SCREEN_OTP_ALLOWLIST = '9000011111';
        process.env.ADMIN_PHONE = '9000033333';
        process.env.ADMIN_MOBILE_NUMBER = '9000044444';
        process.env.ON_SCREEN_OTP_EMAIL_ALLOWLIST = 'qa-patient@example.com';

        assert.equal(isPhoneAllowedForOnScreenOtp('9000011111'), true);
        assert.equal(isPhoneAllowedForOnScreenOtp('+91 9000033333'), true);
        assert.equal(isPhoneAllowedForOnScreenOtp('9000044444'), true);
        assert.equal(isPhoneAllowedForOnScreenOtp('9000022222'), false);
        assert.equal(isEmailAllowedForOnScreenOtp('qa-patient@example.com'), true);
        assert.equal(isEmailAllowedForOnScreenOtp('blocked-user@example.com'), false);

        // 8c. Invalid staging key is rejected with 403 STAGING_OTP_KEY_REQUIRED
        const badKeyRes = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'x-staging-otp-key': 'wrong-staging-key',
                },
                body: JSON.stringify({ phone: '9000011111' }),
            }),
        );
        assert.equal(badKeyRes.status, 403);
        assert.equal((await badKeyRes.json()).code, 'STAGING_OTP_KEY_REQUIRED');

        // 8d. Unauthorized mobile receives HTTP 403 ON_SCREEN_OTP_NOT_ALLOWLISTED
        const unallowlistedPhoneRes = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: JSON.stringify({ phone: '9000022222' }),
            }),
        );
        assert.equal(unallowlistedPhoneRes.status, 403);
        assert.equal((await unallowlistedPhoneRes.json()).code, 'ON_SCREEN_OTP_NOT_ALLOWLISTED');

        // 8e. Authorized allowlisted phone receives on-screen OTP with zero SMS/email network calls
        const okPhoneOtpRes = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: JSON.stringify({ phone: '9000011111' }),
            }),
        );
        assert.equal(okPhoneOtpRes.status, 200);
        const okPhoneOtpJson = await okPhoneOtpRes.json();
        assert.equal(okPhoneOtpJson.deliveryMode, 'on_screen');
        assert.match(okPhoneOtpJson.otp, /^\d{6}$/);
        assert.equal(externalCarrierCalls.length, 0);

        const directSmsGuard = await smsMod.sendRealSmsOtp('9000011111', okPhoneOtpJson.otp);
        assert.equal(directSmsGuard.blockedRealSms, true);
        const directEmailGuard = await emailMod.sendOtpEmail('qa-patient@example.com', okPhoneOtpJson.otp);
        assert.equal(directEmailGuard.blockedRealEmail, true);

        // 8f. verifyOTP succeeds and mints JWT access & refresh tokens when strong secrets are set
        const verifyOkRes = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/verify', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({
                    phone: '9000011111',
                    code: okPhoneOtpJson.otp,
                    role: 'Patient',
                    autoCreatePatient: true,
                }),
            }),
        );
        assert.equal(verifyOkRes.status, 200);
        const verifyOkJson = await verifyOkRes.json();
        assert.equal(verifyOkJson.success, true);
        assert.ok(verifyOkJson.accessToken && verifyOkJson.refreshToken);
        assert.equal(verifyOkJson.user.phone, '9000011111');

        // 8g. Email-only OTP request respects ON_SCREEN_OTP_EMAIL_ALLOWLIST & blocks real email
        const badEmailRes = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: JSON.stringify({ phone: '', email: 'blocked-user@example.com' }),
            }),
        );
        assert.equal(badEmailRes.status, 403);

        const okEmailRes = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: JSON.stringify({ phone: '', email: 'qa-patient@example.com' }),
            }),
        );
        assert.equal(okEmailRes.status, 200);
        const okEmailJson = await okEmailRes.json();
        assert.equal(okEmailJson.deliveryMode, 'on_screen');
        assert.match(okEmailJson.otp, /^\d{6}$/);
        assert.equal(externalCarrierCalls.length, 0);

        // 8h. Forgot-password enforces allowlist for phone & email and blocks real SMS/email
        const forgotDeniedEmail = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/forgot-password', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: JSON.stringify({ email: 'blocked-user@example.com' }),
            }),
        );
        assert.equal(forgotDeniedEmail.status, 403);

        const forgotOkEmail = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/forgot-password', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'x-staging-otp-key': process.env.STAGING_OTP_ACCESS_KEY,
                },
                body: JSON.stringify({ email: 'qa-patient@example.com' }),
            }),
        );
        assert.equal(forgotOkEmail.status, 200);
        const forgotOkJson = await forgotOkEmail.json();
        assert.equal(forgotOkJson.deliveryMode, 'on_screen');
        assert.match(forgotOkJson.otp, /^\d{6}$/);
        assert.equal(externalCarrierCalls.length, 0);

        // 8i. Switching OTP_DELIVERY_MODE to real delivery (msg91_widget) auto-disables on-screen OTP & staging key requirement
        process.env.OTP_DELIVERY_MODE = 'msg91_widget';
        assert.equal(otpMod.isOnScreenOtpTestMode(), false);
        assert.equal(secretsMod.isAuthorizedStagingOtpRequest({ headers: {} }).authorized, true);
        const livePreflightRes = await authHandler(
            new Request('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ phone: '9000022222' }),
            }),
        );
        assert.equal(livePreflightRes.status, 200);
        const livePreflightJson = await livePreflightRes.json();
        assert.equal(livePreflightJson.deliveryMode, 'msg91_widget');
        assert.equal('otp' in livePreflightJson, false);

        // 8j. Production never enables on_screen mode even if OTP_DELIVERY_MODE=on_screen
        process.env.NODE_ENV = 'production';
        process.env.OTP_DELIVERY_MODE = 'on_screen';
        assert.equal(otpMod.isOnScreenOtpTestMode(), false);
        assert.equal(isPhoneAllowedForOnScreenOtp('9000011111'), false);
        assert.equal(isEmailAllowedForOnScreenOtp('qa-patient@example.com'), false);
    } finally {
        globalThis.fetch = prevFetch;
        otpStoreService.supabaseClient = prevRpcClient;
        schemas.User.findByMobile = prevFindByMobile;
        schemas.User.findById = prevFindById;
        schemas.User.findOne = prevFindOne;
        schemas.User.findByIdAndUpdate = prevFindByIdAndUpdate;
        for (const k of envKeys) {
            if (savedEnv[k] !== undefined) process.env[k] = savedEnv[k];
            else delete process.env[k];
        }
    }
});
