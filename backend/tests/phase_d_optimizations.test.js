const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');

const {
    CACHE_TTLS_MS,
    buildCacheKey,
    invalidateNamespace,
    clearAllCache,
    cacheResponse,
} = require('../src/services/apiCacheService');
const {
    getLogLevel,
    shouldLog,
    shouldLogHttpRequest,
} = require('../src/utils/logger');

test('Phase D: admin_metrics TTL is within 30-60s and isolates Admin vs Coordinator scopes', async () => {
    clearAllCache();
    assert.ok(CACHE_TTLS_MS.admin_metrics >= 30000 && CACHE_TTLS_MS.admin_metrics <= 60000);

    const adminReq = {
        method: 'GET',
        baseUrl: '/api/v1',
        path: '/admin/dashboard-metrics',
        query: {},
        user: { id: 'admin-1', role: 'Admin' },
    };
    const coordAReq = {
        method: 'GET',
        baseUrl: '/api/v1',
        path: '/admin/dashboard-metrics',
        query: {},
        user: { id: 'coord-a', role: 'Coordinator' },
    };
    const coordBReq = {
        method: 'GET',
        baseUrl: '/api/v1',
        path: '/admin/dashboard-metrics',
        query: {},
        user: { id: 'coord-b', role: 'Coordinator' },
    };

    const keyAdmin = buildCacheKey('admin_metrics', adminReq);
    const keyCoordA = buildCacheKey('admin_metrics', coordAReq);
    const keyCoordB = buildCacheKey('admin_metrics', coordBReq);

    assert.notEqual(keyAdmin, keyCoordA);
    assert.notEqual(keyCoordA, keyCoordB);
    assert.notEqual(keyAdmin, keyCoordB);

    // Simulate cacheResponse middleware hit/miss & refresh bypass
    const mw = cacheResponse('admin_metrics');
    let dbCalls = 0;
    const makeRes = () => {
        const headers = {};
        const listeners = {};
        return {
            statusCode: 200,
            headersSent: false,
            setHeader(k, v) { headers[k] = v; },
            getHeader(k) { return headers[k]; },
            status(code) { this.statusCode = code; return this; },
            json(body) { this.body = body; return this; },
            on(ev, fn) { listeners[ev] = fn; },
        };
    };

    // 1. Coordinator A MISS -> stores Coordinator A metrics
    const resA1 = makeRes();
    await mw(coordAReq, resA1, () => {
        dbCalls += 1;
        resA1.status(200).json({ success: true, metrics: { patients: 12, scope: 'A' } });
    });
    assert.equal(resA1.getHeader('X-Cache'), 'MISS');
    assert.equal(dbCalls, 1);

    // 2. Coordinator A HIT -> returns cached Coordinator A metrics
    const resA2 = makeRes();
    await mw(coordAReq, resA2, () => {
        dbCalls += 1;
    });
    assert.equal(resA2.getHeader('X-Cache'), 'HIT');
    assert.equal(resA2.body.metrics.scope, 'A');
    assert.equal(dbCalls, 1);

    // 3. Coordinator B MISS -> never receives Coordinator A cached data
    const resB1 = makeRes();
    await mw(coordBReq, resB1, () => {
        dbCalls += 1;
        resB1.status(200).json({ success: true, metrics: { patients: 4, scope: 'B' } });
    });
    assert.equal(resB1.getHeader('X-Cache'), 'MISS');
    assert.equal(resB1.body.metrics.scope, 'B');
    assert.equal(dbCalls, 2);

    // 4. Explicit refresh=true bypasses cache
    const resARefresh = makeRes();
    await mw({ ...coordAReq, query: { refresh: 'true' } }, resARefresh, () => {
        dbCalls += 1;
        resARefresh.status(200).json({ success: true, metrics: { patients: 13, scope: 'A' } });
    });
    assert.equal(resARefresh.getHeader('X-Cache'), 'MISS');
    assert.equal(dbCalls, 3);

    // 5. Mutation invalidation clears admin_metrics namespace
    const removed = invalidateNamespace('admin_metrics');
    assert.ok(removed >= 2);
    const resAAfterInv = makeRes();
    await mw(coordAReq, resAAfterInv, () => {
        dbCalls += 1;
        resAAfterInv.status(200).json({ success: true, metrics: { patients: 14, scope: 'A' } });
    });
    assert.equal(resAAfterInv.getHeader('X-Cache'), 'MISS');
    assert.equal(dbCalls, 4);
    clearAllCache();
});

test('Phase D: LOG_LEVEL excludes OPTIONS and 200 health checks while preserving errors & security events', () => {
    const prevLevel = process.env.LOG_LEVEL;
    const prevEnv = process.env.NODE_ENV;
    try {
        process.env.NODE_ENV = 'production';
        delete process.env.LOG_LEVEL;
        assert.equal(getLogLevel(), 'warn');
        assert.equal(shouldLog('info'), false);
        assert.equal(shouldLog('warn'), true);
        assert.equal(shouldLog('error'), true);

        assert.equal(shouldLogHttpRequest({ method: 'OPTIONS', path: '/api/v1/clinics', statusCode: 204 }), false);
        assert.equal(shouldLogHttpRequest({ method: 'GET', path: '/health', statusCode: 200 }), false);
        assert.equal(shouldLogHttpRequest({ method: 'GET', path: '/gs-health', statusCode: 200 }), false);
        assert.equal(shouldLogHttpRequest({ method: 'GET', path: '/api/v1/clinics', statusCode: 200 }), false);
        assert.equal(shouldLogHttpRequest({ method: 'GET', path: '/api/v1/admin/dashboard-metrics', statusCode: 401 }), true);
        assert.equal(shouldLogHttpRequest({ method: 'GET', path: '/api/v1/admin/dashboard-metrics', statusCode: 403 }), true);
        assert.equal(shouldLogHttpRequest({ method: 'POST', path: '/api/v1/auth/otp/request', statusCode: 429 }), true);
        assert.equal(shouldLogHttpRequest({ method: 'GET', path: '/api/v1/clinics', statusCode: 500 }), true);

        process.env.LOG_LEVEL = 'info';
        assert.equal(shouldLogHttpRequest({ method: 'GET', path: '/api/v1/clinics', statusCode: 200 }), true);
        assert.equal(shouldLogHttpRequest({ method: 'GET', path: '/health', statusCode: 200 }), false);
        assert.equal(shouldLogHttpRequest({ method: 'OPTIONS', path: '/api/v1/clinics', statusCode: 204 }), false);
    } finally {
        if (prevLevel === undefined) delete process.env.LOG_LEVEL;
        else process.env.LOG_LEVEL = prevLevel;
        if (prevEnv === undefined) delete process.env.NODE_ENV;
        else process.env.NODE_ENV = prevEnv;
    }
});

test('Phase D: METRICS_TABLE_COLUMNS and ASSIGNMENT_HISTORY_COLUMNS match actual schema without non-existent columns', () => {
    const metricsSrc = fs.readFileSync(
        path.join(__dirname, '../src/controllers/adminDashboardMetricsController.js'),
        'utf8'
    );
    const schemasSrc = fs.readFileSync(
        path.join(__dirname, '../src/models/Schemas.js'),
        'utf8'
    );

    const metricsBlockMatch = metricsSrc.match(/const METRICS_TABLE_COLUMNS = \{[\s\S]*?\};/);
    assert.ok(metricsBlockMatch, 'METRICS_TABLE_COLUMNS block should exist');
    assert.ok(!metricsBlockMatch[0].includes('is_deleted'), 'users/dentists/clinics do not have is_deleted');
    assert.ok(!metricsBlockMatch[0].includes('deleted_at'), 'users/dentists/clinics do not have deleted_at');
    assert.ok(!metricsBlockMatch[0].includes('specialty,'), 'dentists uses speciality, not specialty');

    const assignColsMatch = schemasSrc.match(/const ASSIGNMENT_HISTORY_COLUMNS = '([^']+)'/);
    assert.ok(assignColsMatch, 'ASSIGNMENT_HISTORY_COLUMNS should exist');
    assert.ok(!assignColsMatch[1].includes('patient_name'), 'patient_assignment_history has no patient_name column');
    assert.ok(!assignColsMatch[1].includes('doctor_name'), 'patient_assignment_history has no doctor_name column');
    assert.ok(!assignColsMatch[1].includes('updated_at'), 'patient_assignment_history has no updated_at column');
});

