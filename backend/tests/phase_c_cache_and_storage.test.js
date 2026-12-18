const assert = require('assert');
const express = require('express');
const http = require('http');

const {
    cacheResponse,
    invalidateOnSuccess,
    getOrSet,
    getCacheStats,
    clearAllCache,
    buildAuthScope,
} = require('../src/services/apiCacheService');
const supabaseStorageService = require('../src/services/supabaseStorageService');
const { supabaseAdmin } = require('../src/config/supabase');

function makeRequest(server, method, path, headers = {}) {
    return new Promise((resolve, reject) => {
        const addr = server.address();
        const req = http.request(
            { hostname: '127.0.0.1', port: addr.port, path, method, headers },
            (res) => {
                let raw = '';
                res.on('data', (c) => { raw += c; });
                res.on('end', () => {
                    resolve({
                        status: res.statusCode,
                        headers: res.headers,
                        body: raw ? JSON.parse(raw) : null,
                    });
                });
            }
        );
        req.on('error', reject);
        req.end();
    });
}

(async () => {
    clearAllCache();
    let dbQueries = 0;
    let version = 1;

    const app = express();
    app.use((req, _res, next) => {
        if (req.headers['x-test-role']) {
            req.user = { role: req.headers['x-test-role'], id: req.headers['x-test-uid'] || '' };
        }
        next();
    });

    app.get('/api/v1/clinics', cacheResponse('clinics', 90 * 1000), async (req, res) => {
        dbQueries += 1;
        await new Promise((r) => setTimeout(r, 25)); // simulate 25ms DB query
        return res.json({
            success: true,
            version,
            scope: req.user ? `${req.user.role}:${req.user.id}` : 'public',
            clinics: [{ id: 'c-1', name: `Clinic v${version}` }],
        });
    });

    app.put('/api/v1/clinics/c-1', invalidateOnSuccess(['clinics']), (_req, res) => {
        version += 1;
        return res.json({ success: true, version });
    });

    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));

    try {
        // 1. Cache MISS then 4 HITs (measure latency & hit rate)
        const tMiss0 = Date.now();
        const r1 = await makeRequest(server, 'GET', '/api/v1/clinics?page=1&limit=50');
        const missMs = Date.now() - tMiss0;
        assert.strictEqual(r1.status, 200);
        assert.strictEqual(r1.headers['x-cache'], 'MISS');
        assert.strictEqual(dbQueries, 1);

        const tHit0 = Date.now();
        for (let i = 0; i < 4; i++) {
            const rh = await makeRequest(server, 'GET', '/api/v1/clinics?limit=50&page=1');
            assert.strictEqual(rh.status, 200);
            assert.strictEqual(rh.headers['x-cache'], 'HIT');
            assert.strictEqual(rh.body.version, 1);
        }
        const avgHitMs = ((Date.now() - tHit0) / 4).toFixed(2);
        assert.strictEqual(dbQueries, 1, 'Expected 4 cached reads to trigger 0 additional DB queries');
        console.log(`✅ 1. Cache HIT/MISS verified: MISS=${missMs}ms vs avg HIT=${avgHitMs}ms (1 DB query for 5 requests)`);

        // 2. Strict authorization scope isolation (Coordinator A vs Coordinator B vs Public)
        const coordA = await makeRequest(server, 'GET', '/api/v1/clinics?page=1&limit=50', {
            'x-test-role': 'Sub-Admin',
            'x-test-uid': 'coord-khammam',
        });
        const coordB = await makeRequest(server, 'GET', '/api/v1/clinics?page=1&limit=50', {
            'x-test-role': 'Sub-Admin',
            'x-test-uid': 'coord-warangal',
        });
        assert.strictEqual(coordA.headers['x-cache'], 'MISS');
        assert.strictEqual(coordB.headers['x-cache'], 'MISS');
        assert.strictEqual(coordA.body.scope, 'Sub-Admin:coord-khammam');
        assert.strictEqual(coordB.body.scope, 'Sub-Admin:coord-warangal');
        console.log('✅ 2. Strict role/account cache isolation verified (zero cross-district leakage)');

        // 3. Automatic invalidation after mutation
        const upd = await makeRequest(server, 'PUT', '/api/v1/clinics/c-1');
        assert.strictEqual(upd.status, 200);
        const afterInv = await makeRequest(server, 'GET', '/api/v1/clinics?page=1&limit=50');
        assert.strictEqual(afterInv.headers['x-cache'], 'MISS');
        assert.strictEqual(afterInv.body.version, 2);
        console.log('✅ 3. Mutation auto-invalidation cleared stale clinics cache immediately');

        // 4. Explicit ?refresh=true bypasses cache
        const forced = await makeRequest(server, 'GET', '/api/v1/clinics?page=1&limit=50&refresh=true');
        assert.strictEqual(forced.headers['x-cache'], 'MISS');
        console.log('✅ 4. ?refresh=true bypasses cache cleanly');

        // 5. Concurrent cache miss coalescing via getOrSet
        let coalescedCalls = 0;
        const results = await Promise.all(
            Array.from({ length: 5 }, () =>
                getOrSet('specialties', 'all', 300000, async () => {
                    coalescedCalls += 1;
                    await new Promise((r) => setTimeout(r, 20));
                    return ['Cardiology', 'Dentistry'];
                })
            )
        );
        assert.strictEqual(coalescedCalls, 1);
        assert.strictEqual(results.length, 5);
        const stats = getCacheStats();
        assert.ok(stats.coalesced >= 4);
        console.log(`✅ 5. 5 concurrent misses coalesced into 1 DB call (stats: ${JSON.stringify(stats)})`);

        // 6. H-3: Anonymous vs Patient vs different Patients never share cache scope
        clearAllCache();
        dbQueries = 0;
        assert.strictEqual(buildAuthScope({}), 'anon');
        assert.strictEqual(buildAuthScope({ user: { role: 'Patient', id: 'pat-1' } }), 'patient:pat-1');
        assert.strictEqual(buildAuthScope({ user: { role: 'Patient', id: 'pat-2' } }), 'patient:pat-2');

        const anonRes = await makeRequest(server, 'GET', '/api/v1/clinics?search=9876');
        const pat1Res = await makeRequest(server, 'GET', '/api/v1/clinics?search=9876', {
            'x-test-role': 'Patient',
            'x-test-uid': 'pat-1',
        });
        const pat2Res = await makeRequest(server, 'GET', '/api/v1/clinics?search=9876', {
            'x-test-role': 'Patient',
            'x-test-uid': 'pat-2',
        });
        assert.strictEqual(anonRes.headers['x-cache'], 'MISS');
        assert.strictEqual(pat1Res.headers['x-cache'], 'MISS');
        assert.strictEqual(pat2Res.headers['x-cache'], 'MISS');
        assert.strictEqual(anonRes.body.scope, 'public');
        assert.strictEqual(pat1Res.body.scope, 'Patient:pat-1');
        assert.strictEqual(pat2Res.body.scope, 'Patient:pat-2');
        console.log('✅ 6. H-3: Anonymous, Patient-1, and Patient-2 scopes are strictly isolated');

        // 7. M-3: Express cacheResponse() coalesces 5 concurrent identical misses into 1 DB query & does not cache failures
        clearAllCache();
        dbQueries = 0;
        let shouldFailOnce = false;
        app.get('/api/v1/districts', cacheResponse('districts', 300 * 1000), async (req, res) => {
            dbQueries += 1;
            await new Promise((r) => setTimeout(r, 35));
            if (shouldFailOnce) {
                shouldFailOnce = false;
                return res.status(500).json({ success: false, message: 'DB timeout' });
            }
            return res.json({ success: true, districts: ['Khammam'] });
        });

        const burst = await Promise.all(
            Array.from({ length: 5 }, () => makeRequest(server, 'GET', '/api/v1/districts'))
        );
        assert.strictEqual(dbQueries, 1, 'Expected 5 concurrent GET /districts misses to trigger only 1 DB query');
        assert.ok(burst.every((r) => r.status === 200 && r.body.districts[0] === 'Khammam'));
        assert.strictEqual(burst.filter((r) => r.headers['x-cache'] === 'COALESCED').length, 4);

        // Failed query is not cached and subsequent request can retry cleanly
        clearAllCache();
        dbQueries = 0;
        shouldFailOnce = true;
        const failedResp = await makeRequest(server, 'GET', '/api/v1/districts');
        assert.strictEqual(failedResp.status, 500);
        const retryResp = await makeRequest(server, 'GET', '/api/v1/districts');
        assert.strictEqual(retryResp.status, 200);
        assert.strictEqual(retryResp.headers['x-cache'], 'MISS');
        assert.strictEqual(dbQueries, 2);
        console.log('✅ 7. M-3: Express cacheResponse() coalesced 5 concurrent misses and never cached 500 failures');

        // 8. M-2: Public vs Private Storage upload cacheControl policy
        const uploadCalls = [];
        const origFrom = supabaseAdmin.storage.from;
        supabaseAdmin.storage.from = (bucket) => ({
            upload: async (path, _buf, opts) => {
                uploadCalls.push({ bucket, path, opts });
                return { data: { path }, error: null };
            },
        });
        try {
            await supabaseStorageService.uploadFile(Buffer.from('img'), 'clinics/c1.jpg', 'image/jpeg');
            await supabaseStorageService.uploadPrivateFile(Buffer.from('pdf'), 'certs/d1.pdf', 'application/pdf');
            assert.strictEqual(uploadCalls[0].bucket, 'dentaguru-storage');
            assert.strictEqual(uploadCalls[0].opts.cacheControl, '86400');
            assert.strictEqual(uploadCalls[1].bucket, 'verification-certificates');
            assert.strictEqual(uploadCalls[1].opts.cacheControl, '0');
            console.log('✅ 8. M-2: Public uploads use cacheControl=86400 and private medical uploads use cacheControl=0');
        } finally {
            supabaseAdmin.storage.from = origFrom;
        }

        console.log('\n🎉 All 8 Phase C cache, isolation, coalescing & storage tests passed!');
    } finally {
        server.close();
    }
})().catch((err) => {
    console.error('❌ phase_c_cache_and_storage.test.js failed:', err);
    process.exit(1);
});
