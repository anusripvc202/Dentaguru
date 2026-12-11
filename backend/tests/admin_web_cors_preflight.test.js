const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');

const ADMIN_STAGING_ORIGIN = 'https://gshealth-admin-staging.onrender.com';

// Configure isolated Staging unit-test environment BEFORE loading Express app
process.env.NODE_ENV = 'staging';
process.env.APP_ENV = 'staging';
process.env.RENDER_EXTERNAL_HOSTNAME = 'dentaguru-backend-test.onrender.com';
process.env.CORS_ORIGIN = `${ADMIN_STAGING_ORIGIN},https://other-staging.gshealth.in`;
process.env.SUPABASE_URL = 'https://ojinzcdldwugpnxrnjcq.supabase.co';
process.env.SUPABASE_ANON_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9qaW56Y2RsZHd1Z3BueHJuamNxIiwicm9sZSI6ImFub24ifQ.unit_test_dummy';
process.env.SUPABASE_SERVICE_ROLE_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9qaW56Y2RsZHd1Z3BueHJuamNxIiwicm9sZSI6InNlcnZpY2Vfcm9sZSJ9.unit_test_dummy';

const app = require('../src/app');

function sendOptions(server, urlPath, headers = {}) {
    const { port } = server.address();
    return new Promise((resolve, reject) => {
        const req = http.request(
            {
                hostname: '127.0.0.1',
                port,
                path: urlPath,
                method: 'OPTIONS',
                headers,
            },
            (res) => {
                let raw = '';
                res.on('data', (chunk) => {
                    raw += chunk;
                });
                res.on('end', () => {
                    resolve({ status: res.statusCode, headers: res.headers, raw });
                });
            }
        );
        req.on('error', reject);
        req.end();
    });
}

test('Admin Web Staging OPTIONS preflight to /api/v1/auth/otp/request permits POST and x-client-portal header while preserving existing CORS behavior', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        // 1. Allowed Admin Web Staging origin with x-client-portal & x-staging-otp-key
        const preflightRes = await sendOptions(server, '/api/v1/auth/otp/request', {
            Origin: ADMIN_STAGING_ORIGIN,
            'Access-Control-Request-Method': 'POST',
            'Access-Control-Request-Headers': 'content-type,x-staging-otp-key,x-client-portal',
        });

        assert.strictEqual(preflightRes.status, 204);
        assert.strictEqual(preflightRes.headers['access-control-allow-origin'], ADMIN_STAGING_ORIGIN);
        assert.strictEqual(preflightRes.headers['access-control-allow-credentials'], 'true');

        const allowedMethods = String(preflightRes.headers['access-control-allow-methods'] || '')
            .split(',')
            .map((m) => m.trim().toUpperCase())
            .filter(Boolean);
        assert.ok(allowedMethods.includes('POST'), `Expected POST in Access-Control-Allow-Methods, got: ${allowedMethods.join(',')}`);

        const allowedHeadersRaw = String(preflightRes.headers['access-control-allow-headers'] || '')
            .split(',')
            .map((h) => h.trim())
            .filter(Boolean);
        const allowedHeadersLower = allowedHeadersRaw.map((h) => h.toLowerCase());

        // New Admin Web portal header (both lowercase and Title-Case per existing convention)
        assert.ok(allowedHeadersRaw.includes('x-client-portal'), 'Expected x-client-portal in Access-Control-Allow-Headers');
        assert.ok(allowedHeadersRaw.includes('X-Client-Portal'), 'Expected X-Client-Portal in Access-Control-Allow-Headers');

        // Existing headers preserved
        for (const expectedHeader of [
            'content-type',
            'authorization',
            'accept',
            'origin',
            'x-requested-with',
            'cache-control',
            'pragma',
            'x-user-id',
            'x-staging-otp-key',
            'x-device-id',
            'x-device-name',
            'x-device-type',
            'x-device-platform',
            'x-app-version',
        ]) {
            assert.ok(
                allowedHeadersLower.includes(expectedHeader),
                `Expected existing header "${expectedHeader}" to remain allowed`
            );
        }

        // 2. Second comma-separated origin in CORS_ORIGIN is also allowed
        const secondOriginRes = await sendOptions(server, '/api/v1/auth/otp/request', {
            Origin: 'https://other-staging.gshealth.in',
            'Access-Control-Request-Method': 'POST',
            'Access-Control-Request-Headers': 'content-type,x-client-portal',
        });
        assert.strictEqual(secondOriginRes.status, 204);
        assert.strictEqual(secondOriginRes.headers['access-control-allow-origin'], 'https://other-staging.gshealth.in');

        // 3. Staging loopback origin remains allowed alongside explicit CORS_ORIGIN
        const loopbackRes = await sendOptions(server, '/api/v1/auth/otp/request', {
            Origin: 'http://localhost:5174',
            'Access-Control-Request-Method': 'POST',
            'Access-Control-Request-Headers': 'content-type,x-client-portal',
        });
        assert.strictEqual(loopbackRes.status, 204);
        assert.strictEqual(loopbackRes.headers['access-control-allow-origin'], 'http://localhost:5174');

        // 4. Unlisted external origin remains rejected
        const evilRes = await sendOptions(server, '/api/v1/auth/otp/request', {
            Origin: 'https://evil-attacker.example',
            'Access-Control-Request-Method': 'POST',
            'Access-Control-Request-Headers': 'content-type,x-client-portal',
        });
        assert.strictEqual(evilRes.headers['access-control-allow-origin'], undefined);
    } finally {
        await new Promise((resolve) => server.close(resolve));
    }
});
