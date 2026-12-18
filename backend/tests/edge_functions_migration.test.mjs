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
