const assert = require('assert');
const http = require('http');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://ojinzcdldwugpnxrnjcq.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-key';

const supabaseModule = require('../src/config/supabase');

let probeCalls = 0;
let nextProbeResult = { configured: true, status: 'connected' };
let probeDelayMs = 20;

supabaseModule.checkSupabaseHealth = async () => {
    probeCalls += 1;
    await new Promise((r) => setTimeout(r, probeDelayMs));
    return { ...nextProbeResult };
};

const app = require('../src/app');

function requestHealth(server, query = '') {
    return new Promise((resolve, reject) => {
        const addr = server.address();
        const req = http.get(
            { hostname: '127.0.0.1', port: addr.port, path: `/health${query}` },
            (res) => {
                let raw = '';
                res.on('data', (chunk) => { raw += chunk; });
                res.on('end', () => {
                    try {
                        resolve({ status: res.statusCode, body: JSON.parse(raw) });
                    } catch (e) {
                        reject(e);
                    }
                });
            }
        );
        req.on('error', reject);
    });
}

(async () => {
    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));

    try {
        // 1. Sequential /health hits within 60s TTL execute only 1 DB probe
        app.resetHealthCache();
        probeCalls = 0;
        nextProbeResult = { configured: true, status: 'connected' };

        const r1 = await requestHealth(server);
        assert.strictEqual(r1.status, 200);
        assert.strictEqual(r1.body.status, 'healthy');
        assert.strictEqual(r1.body.services.supabase.cached, false);

        for (let i = 0; i < 4; i++) {
            const rn = await requestHealth(server);
            assert.strictEqual(rn.status, 200);
            assert.strictEqual(rn.body.services.supabase.cached, true);
        }
        assert.strictEqual(probeCalls, 1, 'Expected 5 sequential /health probes within 60s to trigger only 1 DB query');
        console.log('✅ 1. 60s health cache deduplicated 5 sequential /health hits into 1 Supabase probe');

        // 2. Concurrent /health hits share a single in-flight probe
        app.resetHealthCache();
        probeCalls = 0;
        probeDelayMs = 60;
        const concurrent = await Promise.all([
            requestHealth(server),
            requestHealth(server),
            requestHealth(server),
            requestHealth(server),
        ]);
        assert.ok(concurrent.every((r) => r.status === 200));
        assert.strictEqual(probeCalls, 1, 'Expected 4 concurrent /health probes to share 1 in-flight DB query');
        console.log('✅ 2. 4 concurrent /health hits deduplicated into 1 in-flight Supabase probe');

        // 3. Explicit ?refresh=true bypasses cache
        probeDelayMs = 10;
        const refreshed = await requestHealth(server, '?refresh=true');
        assert.strictEqual(refreshed.status, 200);
        assert.strictEqual(refreshed.body.services.supabase.cached, false);
        assert.strictEqual(probeCalls, 2);
        console.log('✅ 3. /health?refresh=true bypasses cache cleanly');

        // 4. Unhealthy/timeout result returns HTTP 503 and caches briefly instead of hammering DB
        app.resetHealthCache();
        probeCalls = 0;
        nextProbeResult = { configured: true, status: 'timeout', message: 'Database connectivity check timed out.' };
        const bad1 = await requestHealth(server);
        const bad2 = await requestHealth(server);
        assert.strictEqual(bad1.status, 503);
        assert.strictEqual(bad2.status, 503);
        assert.strictEqual(bad2.body.services.supabase.cached, true);
        assert.strictEqual(probeCalls, 1);
        console.log('✅ 4. Unhealthy/timeout /health returns 503 and prevents DB hammering');

        console.log('\n🎉 All 4 Phase A health-cache tests passed!');
    } finally {
        server.close();
    }
})().catch((err) => {
    console.error('❌ health_cache.test.js failed:', err);
    process.exit(1);
});
