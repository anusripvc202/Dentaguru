process.env.NODE_ENV = 'test';

const assert = require('assert');
const app = require('../src/app');

function runTests() {
    let passed = 0;

    // 1. Auth API path detection ensures generalLimiter never blocks /api/v1/auth/*
    assert.strictEqual(app.isAuthApiPath({ originalUrl: '/api/v1/auth/otp/request' }), true);
    assert.strictEqual(app.isAuthApiPath({ originalUrl: '/api/v1/auth/otp/verify?foo=1' }), true);
    assert.strictEqual(app.isAuthApiPath({ originalUrl: '/api/v1/auth/login' }), true);
    assert.strictEqual(app.isAuthApiPath({ originalUrl: '/api/v1/appointments' }), false);
    assert.strictEqual(app.isAuthApiPath({ originalUrl: '/api/v1/referrals/my-referrals' }), false);
    assert.strictEqual(app.isAuthApiPath({ originalUrl: '/api/v1/doctor/favourite-doctors' }), false);
    passed++;

    // 2. Loopback IP detection
    assert.strictEqual(app.isLoopbackIp('127.0.0.1'), true);
    assert.strictEqual(app.isLoopbackIp('::1'), true);
    assert.strictEqual(app.isLoopbackIp('::ffff:127.0.0.1'), true);
    assert.strictEqual(app.isLoopbackIp('203.0.113.10'), false);
    assert.strictEqual(app.isLoopbackIp(''), false);
    passed++;

    // 3. Strict production config (non-staging production)
    const prodCfg = app.buildRateLimitConfig({
        NODE_ENV: 'production',
        SUPABASE_URL: 'https://example-prod.supabase.co',
    });
    assert.strictEqual(prodCfg.isStrictProduction, true);
    assert.strictEqual(prodCfg.skipLoopback, false);
    assert.strictEqual(prodCfg.generalMax, 1500);
    assert.strictEqual(prodCfg.authMax, 100);
    passed++;

    // 4. Staging cloud config (NODE_ENV=production pointing to staging Supabase)
    const stagingCfg = app.buildRateLimitConfig({
        NODE_ENV: 'production',
        SUPABASE_URL: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
    });
    assert.strictEqual(stagingCfg.isStrictProduction, false);
    assert.strictEqual(stagingCfg.isStaging, true);
    assert.strictEqual(stagingCfg.skipLoopback, false);
    assert.strictEqual(stagingCfg.generalMax, 5000);
    assert.strictEqual(stagingCfg.authMax, 500);
    passed++;

    // 5. Local development config (even when pointed at staging Supabase)
    const devCfg = app.buildRateLimitConfig({
        NODE_ENV: 'development',
        SUPABASE_URL: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
    });
    assert.strictEqual(devCfg.isStrictProduction, false);
    assert.strictEqual(devCfg.skipLoopback, true);
    assert.strictEqual(devCfg.generalMax, 5000);
    assert.strictEqual(devCfg.authMax, 500);
    passed++;

    console.log(`✅ rate_limit_config.test.js: ${passed}/${passed} assertions passed`);
}

runTests();
