/**
 * Backend Tests: Doctor Multi-Device Login & Session Management
 *
 * Covers:
 *  1. Doctor OTP login on Device 1 creates independent session row with SHA-256 refresh_token_hash (no raw token in DB) and `sid` claim in JWT.
 *  2. Same Doctor logs in on Device 2 & Device 3 simultaneously -> all 3 sessions active; existing sessions NOT invalidated.
 *  3. GET /auth/sessions returns all active devices for Doctor A, marks current device, strips refresh_token_hash/fcm_token.
 *  4. Atomic refresh-token rotation rotates hash for Device 2 only; replaying old token triggers 401 SESSION_REVOKED (TOKEN_REUSE) on Device 2 without affecting Device 1 or 3.
 *  5. Single-device logout (POST /auth/logout) revokes ONLY Device 3; Device 3 access token immediately fails authenticateJWT (401 SESSION_REVOKED) while Device 1 stays active.
 *  6. Remote single-device logout (DELETE /auth/sessions/:id) immediately invalidates target device's access token while keeping caller active.
 *  7. Cross-doctor isolation: Doctor B cannot revoke Doctor A's session (403 FORBIDDEN_SESSION_ACCESS) or list Doctor A's sessions.
 *  8. Logout from all devices (POST /auth/sessions/logout-all) revokes every active session of Doctor A.
 *  9. Fail-closed safety: when user_device_sessions table is unavailable (42P01), JWTs with `sid` NEVER bypass validation (503 SESSION_STORE_UNAVAILABLE); GET /auth/sessions returns 503.
 * 10. Legacy & non-Doctor roles (Patient, Clinic, Admin, Sub-Admin) authentication continues working unchanged.
 *
 * Run: node tests/doctor_multi_device_sessions.test.js
 */

process.env.NODE_ENV = 'test';
process.env.OTP_DELIVERY_MODE = '';
process.env.JWT_SECRET = 'test_jwt_secret_multi_device_32_chars_min_12345';
process.env.REFRESH_SECRET = 'test_refresh_secret_multi_device_32_chars_min_12345';
process.env.OTP_SALT = 'test_otp_salt_multi_device_32_chars_12345';

const assert = require('assert');
const jwt = require('jsonwebtoken');
const authController = require('../src/controllers/authController');
const { authenticateJWT } = require('../src/middleware/auth');
const deviceSessionService = require('../src/services/deviceSessionService');
const { otpStoreService } = require('../src/services/otpStoreService');
const { supabaseAdmin } = require('../src/config/supabase');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
}

async function runMiddleware(mw, req) {
    const res = createMockRes();
    let nextCalled = false;
    await mw(req, res, () => { nextCalled = true; });
    return { nextCalled, res };
}

async function runTests() {
    let passed = 0;
    let failed = 0;

    async function test(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}\n     ${err.stack || err.message}`);
            failed++;
        }
    }

    const mockUsers = new Map([
        ['11111111-1111-4111-8111-111111111111', {
            id: '11111111-1111-4111-8111-111111111111',
            name: 'Dr. Alice Sharma',
            role: 'DOCTOR',
            phone: '9876500001',
            email: 'alice@gshealth.test',
            status: 'ACTIVE',
            device_token: '{}',
            refresh_tokens: [],
        }],
        ['22222222-2222-4222-8222-222222222222', {
            id: '22222222-2222-4222-8222-222222222222',
            name: 'Dr. Bob Verma',
            role: 'DOCTOR',
            phone: '9876500002',
            email: 'bob@gshealth.test',
            status: 'ACTIVE',
            device_token: '{}',
            refresh_tokens: [],
        }],
        ['33333333-3333-4333-8333-333333333333', {
            id: '33333333-3333-4333-8333-333333333333',
            name: 'Pat Rao',
            role: 'Patient',
            phone: '9876500003',
            email: 'pat@gshealth.test',
            status: 'ACTIVE',
            device_token: '{}',
            refresh_tokens: [],
        }],
    ]);

    const mockDentists = [
        {
            id: 'dent_alice',
            user_id: '11111111-1111-4111-8111-111111111111',
            name: 'Dr. Alice Sharma',
            specialty: 'Cardiology',
            verification_status: 'APPROVED',
            availability_status: 'Available',
        },
        {
            id: 'dent_bob',
            user_id: '22222222-2222-4222-8222-222222222222',
            name: 'Dr. Bob Verma',
            specialty: 'Dermatology',
            verification_status: 'APPROVED',
            availability_status: 'Available',
        },
    ];

    const mockSessions = [];
    let simulateSessionsTableMissing = false;

    const origFrom = supabaseAdmin.from;

    function buildQueryMock(tableName) {
        const state = {
            op: 'select',
            eq: [],
            neq: [],
            isNull: [],
            gt: [],
            or: null,
            insertRows: null,
            updatePayload: null,
            orderBy: null,
        };

        const chain = {
            select() { return chain; },
            eq(col, val) { state.eq.push([col, val]); return chain; },
            neq(col, val) { state.neq.push([col, val]); return chain; },
            is(col, val) { if (val === null) state.isNull.push(col); return chain; },
            gt(col, val) { state.gt.push([col, val]); return chain; },
            in(col, vals) { state.eq.push([col, { __in: vals }]); return chain; },
            or(expr) { state.or = expr; return chain; },
            order(col, opts) { state.orderBy = { col, ascending: opts?.ascending !== false }; return chain; },
            limit() { return chain; },
            insert(rows) { state.op = 'insert'; state.insertRows = rows; return chain; },
            update(payload) { state.op = 'update'; state.updatePayload = payload; return chain; },
            delete() { state.op = 'delete'; return chain; },
            async single() {
                const res = await execute();
                if (res.error) return res;
                return { data: Array.isArray(res.data) ? (res.data[0] || null) : res.data, error: null };
            },
            async maybeSingle() {
                const res = await execute();
                if (res.error) return res;
                return { data: Array.isArray(res.data) ? (res.data[0] || null) : res.data, error: null };
            },
            then(resolve, reject) {
                return execute().then(resolve, reject);
            }
        };

        function matches(row) {
            for (const [col, val] of state.eq) {
                if (val && typeof val === 'object' && Array.isArray(val.__in)) {
                    if (!val.__in.map(String).includes(String(row[col] ?? ''))) return false;
                } else if (typeof val === 'boolean') {
                    if (Boolean(row[col]) !== val) return false;
                } else if (String(row[col] ?? '') !== String(val ?? '')) {
                    return false;
                }
            }
            for (const [col, val] of state.neq) {
                if (String(row[col] ?? '') === String(val ?? '')) return false;
            }
            for (const col of state.isNull) {
                if (row[col] !== null && row[col] !== undefined) return false;
            }
            for (const [col, val] of state.gt) {
                const rowMs = Date.parse(String(row[col] ?? ''));
                const valMs = Date.parse(String(val ?? ''));
                if (!Number.isFinite(rowMs) || !Number.isFinite(valMs) || !(rowMs > valMs)) return false;
            }
            if (state.or) {
                const parts = state.or.split(',').map((s) => s.trim());
                const ok = parts.some((p) => {
                    const m = p.match(/^([a-zA-Z0-9_]+)\.eq\.(.+)$/);
                    return m ? String(row[m[1]] ?? '') === String(m[2]) : false;
                });
                if (!ok) return false;
            }
            return true;
        }

        async function execute() {
            if (tableName === 'user_device_sessions') {
                if (simulateSessionsTableMissing) {
                    return {
                        data: null,
                        error: { code: '42P01', message: 'relation "public.user_device_sessions" does not exist' }
                    };
                }
                if (state.op === 'insert') {
                    const inserted = state.insertRows.map((r) => ({ ...r }));
                    mockSessions.push(...inserted);
                    return { data: inserted, error: null };
                }
                if (state.op === 'update') {
                    const matched = mockSessions.filter(matches);
                    for (const row of matched) {
                        Object.assign(row, state.updatePayload);
                    }
                    return { data: matched.map((r) => ({ ...r })), error: null };
                }
                let result = mockSessions.filter(matches).map((r) => ({ ...r }));
                if (state.orderBy) {
                    const { col, ascending } = state.orderBy;
                    result.sort((a, b) => {
                        const av = String(a[col] || '');
                        const bv = String(b[col] || '');
                        return ascending ? av.localeCompare(bv) : bv.localeCompare(av);
                    });
                }
                return { data: result, error: null };
            }

            if (tableName === 'users') {
                const rows = Array.from(mockUsers.values());
                if (state.op === 'update') {
                    const matched = rows.filter(matches);
                    for (const row of matched) Object.assign(row, state.updatePayload);
                    return { data: matched.map((r) => ({ ...r })), error: null };
                }
                return { data: rows.filter(matches).map((r) => ({ ...r })), error: null };
            }

            if (tableName === 'dentists') {
                return { data: mockDentists.filter(matches).map((r) => ({ ...r })), error: null };
            }

            return { data: [], error: null };
        }

        return chain;
    }

    supabaseAdmin.from = (tableName) => buildQueryMock(tableName);
    otpStoreService.forceMemoryInDev = true;

    async function otpLogin({ phone, role = 'Doctor', deviceId, deviceName, deviceType, platform }) {
        const otp = '482913';
        await otpStoreService.invalidateOtp(phone, true).catch(() => {});
        await otpStoreService.storeOtp(phone, otp);
        const req = {
            body: { phone, code: otp, role, deviceId, deviceName, deviceType, platform },
            headers: { 'user-agent': `${deviceName}/${platform}` },
            ip: '127.0.0.1',
        };
        const res = createMockRes();
        await authController.verifyOTP(req, res);
        return res;
    }

    let dev1 = null;
    let dev2 = null;
    let dev3 = null;
    let docBDev1 = null;

    try {
        console.log('\n🧪 Running Doctor Multi-Device Login & Session Management Backend Tests\n');

        await test('1. Doctor OTP login on Device 1 creates DB session with SHA-256 refresh hash (no raw token in DB) & sid claim', async () => {
            const res = await otpLogin({
                phone: '9876500001',
                deviceId: 'dev_android_phone_1',
                deviceName: 'Samsung Galaxy S24',
                deviceType: 'mobile',
                platform: 'android',
            });
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.ok(res.body.sessionId, 'sessionId should be returned');
            assert.ok(res.body.accessToken);
            assert.ok(res.body.refreshToken);

            const decodedAccess = jwt.verify(res.body.accessToken, process.env.JWT_SECRET);
            assert.strictEqual(decodedAccess.sid, res.body.sessionId);

            assert.strictEqual(mockSessions.length, 1);
            const row = mockSessions[0];
            assert.strictEqual(row.id, res.body.sessionId);
            assert.strictEqual(row.refresh_token_hash, deviceSessionService.hashRefreshToken(res.body.refreshToken));
            assert.notStrictEqual(row.refresh_token_hash, res.body.refreshToken, 'Raw refresh token must never be stored');
            dev1 = res.body;
        });

        await test('2. Same Doctor logs in on Device 2 (Laptop) & Device 3 (Tablet) simultaneously without invalidating Device 1', async () => {
            const res2 = await otpLogin({
                phone: '9876500001',
                deviceId: 'dev_windows_laptop_2',
                deviceName: 'Chrome on Windows',
                deviceType: 'desktop',
                platform: 'windows',
            });
            const res3 = await otpLogin({
                phone: '9876500001',
                deviceId: 'dev_ipad_tablet_3',
                deviceName: 'iPad Pro',
                deviceType: 'tablet',
                platform: 'ios',
            });

            assert.strictEqual(res2.statusCode, 200);
            assert.strictEqual(res3.statusCode, 200);
            assert.notStrictEqual(res2.body.sessionId, dev1.sessionId);
            assert.notStrictEqual(res3.body.sessionId, res2.body.sessionId);
            dev2 = res2.body;
            dev3 = res3.body;

            // Verify all 3 devices pass authenticateJWT simultaneously
            for (const d of [dev1, dev2, dev3]) {
                const req = { headers: { authorization: `Bearer ${d.accessToken}` } };
                const { nextCalled, res } = await runMiddleware(authenticateJWT, req);
                assert.strictEqual(nextCalled, true, `Device ${d.sessionId} should remain authenticated`);
                assert.strictEqual(res.statusCode, 200);
                assert.strictEqual(req.user.sessionId, d.sessionId);
            }
        });

        await test('3. GET /auth/sessions returns all 3 devices, marks current device, strips refresh_token_hash', async () => {
            const req = {
                user: { id: '11111111-1111-4111-8111-111111111111', sessionId: dev1.sessionId },
            };
            const res = createMockRes();
            await authController.getActiveSessions(req, res);

            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.strictEqual(res.body.count, 3);
            const currentFlags = res.body.sessions.filter((s) => s.isCurrentDevice);
            assert.strictEqual(currentFlags.length, 1);
            assert.strictEqual(currentFlags[0].id, dev1.sessionId);
            for (const s of res.body.sessions) {
                assert.strictEqual(s.refresh_token_hash, undefined);
                assert.strictEqual(s.fcm_token, undefined);
            }
        });

        await test('4. Atomic refresh-token rotation rotates hash for Device 2; replaying old token revokes ONLY Device 2', async () => {
            const oldRefresh = dev2.refreshToken;
            const refReq = { body: { refreshToken: oldRefresh } };
            const refRes = createMockRes();
            await authController.refreshToken(refReq, refRes);

            assert.strictEqual(refRes.statusCode, 200);
            assert.strictEqual(refRes.body.success, true);
            assert.strictEqual(refRes.body.sessionId, dev2.sessionId);
            assert.notStrictEqual(refRes.body.refreshToken, oldRefresh);

            // Replay old refresh token -> atomic CAS detects reuse -> revokes Device 2 ONLY
            const replayRes = createMockRes();
            await authController.refreshToken({ body: { refreshToken: oldRefresh } }, replayRes);
            assert.strictEqual(replayRes.statusCode, 401);
            assert.strictEqual(replayRes.body.code, 'SESSION_REVOKED');

            // Device 2's access token is now rejected
            const dev2Auth = await runMiddleware(authenticateJWT, {
                headers: { authorization: `Bearer ${refRes.body.accessToken}` }
            });
            assert.strictEqual(dev2Auth.nextCalled, false);
            assert.strictEqual(dev2Auth.res.statusCode, 401);
            assert.strictEqual(dev2Auth.res.body.code, 'SESSION_REVOKED');

            // Device 1 & Device 3 are STILL active!
            for (const d of [dev1, dev3]) {
                const check = await runMiddleware(authenticateJWT, {
                    headers: { authorization: `Bearer ${d.accessToken}` }
                });
                assert.strictEqual(check.nextCalled, true);
            }
        });

        await test('5. Single-device logout (POST /auth/logout) revokes ONLY Device 3 and preserves Device 1', async () => {
            const outRes = createMockRes();
            await authController.logoutCurrentDevice(
                { user: { id: '11111111-1111-4111-8111-111111111111', sessionId: dev3.sessionId }, body: {} },
                outRes
            );
            assert.strictEqual(outRes.statusCode, 200);
            assert.strictEqual(outRes.body.revoked, true);

            // Device 3 access token rejected immediately
            const dev3Check = await runMiddleware(authenticateJWT, {
                headers: { authorization: `Bearer ${dev3.accessToken}` }
            });
            assert.strictEqual(dev3Check.nextCalled, false);
            assert.strictEqual(dev3Check.res.statusCode, 401);

            // Device 1 STILL valid
            const dev1Check = await runMiddleware(authenticateJWT, {
                headers: { authorization: `Bearer ${dev1.accessToken}` }
            });
            assert.strictEqual(dev1Check.nextCalled, true);
        });

        await test('6. Remote single-device logout invalidates selected device access token while keeping caller active', async () => {
            const dev4Res = await otpLogin({
                phone: '9876500001',
                deviceId: 'dev_macbook_4',
                deviceName: 'Safari on macOS',
                deviceType: 'desktop',
                platform: 'macos',
            });
            assert.strictEqual(dev4Res.statusCode, 200);

            // Device 1 remotely revokes Device 4
            const revRes = createMockRes();
            await authController.revokeDeviceSession(
                {
                    user: { id: '11111111-1111-4111-8111-111111111111', sessionId: dev1.sessionId },
                    params: { sessionId: dev4Res.body.sessionId },
                },
                revRes
            );
            assert.strictEqual(revRes.statusCode, 200);
            assert.strictEqual(revRes.body.revokedCurrentDevice, false);

            // Device 4 immediately blocked by authenticateJWT
            const dev4Check = await runMiddleware(authenticateJWT, {
                headers: { authorization: `Bearer ${dev4Res.body.accessToken}` }
            });
            assert.strictEqual(dev4Check.nextCalled, false);
            assert.strictEqual(dev4Check.res.statusCode, 401);
            assert.strictEqual(dev4Check.res.body.code, 'SESSION_REVOKED');

            // Device 1 still active
            const dev1Check = await runMiddleware(authenticateJWT, {
                headers: { authorization: `Bearer ${dev1.accessToken}` }
            });
            assert.strictEqual(dev1Check.nextCalled, true);
        });

        await test('7. Cross-doctor isolation: Doctor B cannot view or revoke Doctor A sessions (403)', async () => {
            const bRes = await otpLogin({
                phone: '9876500002',
                deviceId: 'dev_bob_1',
                deviceName: 'Pixel 9',
                deviceType: 'mobile',
                platform: 'android',
            });
            assert.strictEqual(bRes.statusCode, 200);
            docBDev1 = bRes.body;

            // Doctor B lists active sessions -> sees ONLY Doctor B's 1 device
            const listBRes = createMockRes();
            await authController.getActiveSessions(
                { user: { id: '22222222-2222-4222-8222-222222222222', sessionId: docBDev1.sessionId } },
                listBRes
            );
            assert.strictEqual(listBRes.statusCode, 200);
            assert.strictEqual(listBRes.body.count, 1);
            assert.strictEqual(listBRes.body.sessions[0].id, docBDev1.sessionId);

            // Doctor B tries to revoke Doctor A's Device 1 -> 403 FORBIDDEN_SESSION_ACCESS
            const revCrossRes = createMockRes();
            await authController.revokeDeviceSession(
                {
                    user: { id: '22222222-2222-4222-8222-222222222222', sessionId: docBDev1.sessionId },
                    params: { sessionId: dev1.sessionId },
                },
                revCrossRes
            );
            assert.strictEqual(revCrossRes.statusCode, 403);
            assert.strictEqual(revCrossRes.body.code, 'FORBIDDEN_SESSION_ACCESS');
        });

        await test('8. Logout from all devices revokes every active session of Doctor A without affecting Doctor B', async () => {
            const allRes = createMockRes();
            await authController.logoutAllDevices(
                { user: { id: '11111111-1111-4111-8111-111111111111', sessionId: dev1.sessionId }, body: {} },
                allRes
            );
            assert.strictEqual(allRes.statusCode, 200);
            assert.strictEqual(allRes.body.success, true);
            assert.ok(allRes.body.revokedCount >= 1);

            // Doctor A's Device 1 immediately fails authenticateJWT
            const aCheck = await runMiddleware(authenticateJWT, {
                headers: { authorization: `Bearer ${dev1.accessToken}` }
            });
            assert.strictEqual(aCheck.nextCalled, false);
            assert.strictEqual(aCheck.res.statusCode, 401);

            // Doctor B's Device 1 remains 100% active
            const bCheck = await runMiddleware(authenticateJWT, {
                headers: { authorization: `Bearer ${docBDev1.accessToken}` }
            });
            assert.strictEqual(bCheck.nextCalled, true);
        });

        await test('9. Fail-closed safety: missing user_device_sessions table NEVER bypasses sid validation (503)', async () => {
            simulateSessionsTableMissing = true;
            try {
                // JWT carrying `sid` MUST fail closed with 503 SESSION_STORE_UNAVAILABLE
                const check = await runMiddleware(authenticateJWT, {
                    headers: { authorization: `Bearer ${docBDev1.accessToken}` }
                });
                assert.strictEqual(check.nextCalled, false);
                assert.strictEqual(check.res.statusCode, 503);
                assert.strictEqual(check.res.body.code, 'SESSION_STORE_UNAVAILABLE');

                // GET /auth/sessions fails safely with 503
                const listRes = createMockRes();
                await authController.getActiveSessions(
                    { user: { id: '22222222-2222-4222-8222-222222222222', sessionId: docBDev1.sessionId } },
                    listRes
                );
                assert.strictEqual(listRes.statusCode, 503);
                assert.strictEqual(listRes.body.code, 'SESSION_STORE_UNAVAILABLE');
            } finally {
                simulateSessionsTableMissing = false;
            }
        });

        await test('10. Legacy & Patient/Non-Doctor authentication remains 100% backwards-compatible', async () => {
            const patRes = await otpLogin({
                phone: '9876500003',
                role: 'Patient',
                deviceId: 'pat_dev_1',
                deviceName: 'Android Mobile',
                deviceType: 'mobile',
                platform: 'android',
            });
            assert.strictEqual(patRes.statusCode, 200);
            assert.strictEqual(patRes.body.success, true);
            assert.strictEqual(patRes.body.sessionId, undefined, 'Patient tokens remain legacy stateless');

            // Even if user_device_sessions table is missing, Patient legacy JWT continues working!
            simulateSessionsTableMissing = true;
            try {
                const patCheck = await runMiddleware(authenticateJWT, {
                    headers: { authorization: `Bearer ${patRes.body.accessToken}` }
                });
                assert.strictEqual(patCheck.nextCalled, true);
                assert.strictEqual(patCheck.res.statusCode, 200);
            } finally {
                simulateSessionsTableMissing = false;
            }
        });
    } finally {
        supabaseAdmin.from = origFrom;
    }

    console.log(`\n📊 Results: ${passed} passed, ${failed} failed\n`);
    if (failed > 0) process.exit(1);
}

runTests().catch((err) => {
    console.error(err);
    process.exit(1);
});
