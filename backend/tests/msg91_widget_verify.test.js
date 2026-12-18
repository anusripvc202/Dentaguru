const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_msg91_widget_jwt_secret_001';
process.env.REFRESH_SECRET = 'test_msg91_widget_refresh_secret_001';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://test.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';

const supabaseConfig = require('../src/config/supabase');
const authController = require('../src/controllers/authController');

const dbState = {
    users: [
        {
            id: '11111111-1111-4111-8111-111111111101',
            name: 'Priya Sharma',
            email: 'priya@gshealth.test',
            phone: '9876543210',
            role: 'Patient',
            status: 'ACTIVE',
            languages: ['English'],
        },
        {
            id: '22222222-2222-4222-8222-222222222102',
            name: 'Dr. Vikram Rao',
            email: 'vikram@gshealth.test',
            phone: '9123456780',
            role: 'Dentist',
            status: 'ACTIVE',
            languages: ['English'],
        },
    ],
    dentists: [
        {
            id: '33333333-3333-4333-8333-333333333103',
            user_id: '22222222-2222-4222-8222-222222222102',
            speciality: 'Orthodontics',
            qualifications: 'MDS',
            availability_status: 'Available',
            is_available: true,
        },
    ],
    clinics: [],
    device_sessions: [],
};

function makeQueryBuilder(table) {
    const filters = [];
    let pendingInsert = null;
    let pendingUpdate = null;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'in') return f.vals.map(String).includes(String(row[f.col] ?? ''));
        if (f.type === 'or') {
            return f.expr.split(',').some((clause) => {
                const m = clause.trim().match(/^(\w+)\.(eq|ilike)\.(.+)$/);
                if (!m) return false;
                if (m[2] === 'ilike') return String(row[m[1]] ?? '').toLowerCase() === m[3].toLowerCase();
                return String(row[m[1]] ?? '') === m[3];
            });
        }
        return true;
    });

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        if (pendingInsert) {
            const items = Array.isArray(pendingInsert) ? pendingInsert : [pendingInsert];
            const inserted = items.map((item, idx) => {
                const row = { id: item.id || `gen-${list.length + idx + 1}`, created_at: new Date().toISOString(), ...item };
                list.push(row);
                return { ...row };
            });
            return { data: singleMode ? (inserted[0] || null) : inserted, error: null };
        }
        if (pendingUpdate) {
            const updated = [];
            for (const row of list) {
                if (matches(row)) {
                    Object.assign(row, pendingUpdate);
                    updated.push({ ...row });
                }
            }
            return { data: singleMode ? (updated[0] || null) : updated, error: null };
        }
        const res = list.filter(matches).map((r) => ({ ...r }));
        return { data: singleMode ? (res[0] || null) : res, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(c, v) { filters.push({ type: 'eq', col: c, val: v }); return builder; },
        in(c, v) { filters.push({ type: 'in', col: c, vals: Array.isArray(v) ? v : [v] }); return builder; },
        ilike(c, v) { filters.push({ type: 'eq', col: c, val: v }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        order() { return builder; },
        limit() { return builder; },
        insert(p) { pendingInsert = p; return builder; },
        update(p) { pendingUpdate = p; return builder; },
        maybeSingle() { return execute('maybeSingle'); },
        single() { return execute('single'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

const origFrom = supabaseConfig.supabaseAdmin.from.bind(supabaseConfig.supabaseAdmin);
supabaseConfig.supabaseAdmin.from = (table) => {
    if (Object.prototype.hasOwnProperty.call(dbState, table)) {
        return makeQueryBuilder(table);
    }
    return origFrom(table);
};

const app = require('../src/app');

function postJson(server, path, body) {
    return new Promise((resolve, reject) => {
        const addr = server.address();
        const payload = JSON.stringify(body);
        const req = http.request(
            {
                hostname: '127.0.0.1',
                port: addr.port,
                path,
                method: 'POST',
                headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) },
            },
            (res) => {
                let raw = '';
                res.on('data', (c) => { raw += c; });
                res.on('end', () => {
                    let json = {};
                    try { json = JSON.parse(raw); } catch (_) {}
                    resolve({ status: res.statusCode, body: json });
                });
            }
        );
        req.on('error', reject);
        req.write(payload);
        req.end();
    });
}

test('MSG91 OTP widget server verification checks verifyAccessToken with MSG91_AUTHKEY and creates session only on success', async () => {
    const prevAuthkey = process.env.MSG91_AUTHKEY;
    const prevDeliveryMode = process.env.OTP_DELIVERY_MODE;
    process.env.MSG91_AUTHKEY = 'server_only_msg91_authkey_123';
    process.env.OTP_DELIVERY_MODE = 'msg91_widget';

    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        // 1. /auth/otp/request returns msg91_widget preflight without calling SMS gateway
        const reqOtpRes = await postJson(server, '/api/v1/auth/otp/request', {
            phone: '9876543210',
            provider: 'msg91_widget',
        });
        assert.equal(reqOtpRes.status, 200);
        assert.equal(reqOtpRes.body.success, true);
        assert.equal(reqOtpRes.body.deliveryMode, 'msg91_widget');

        // 2. Rejected when MSG91 verifyAccessToken returns error (invalid or expired token)
        authController._setMsg91VerifyAccessTokenOverride(async ({ authkey, accessToken }) => {
            assert.equal(authkey, 'server_only_msg91_authkey_123');
            assert.equal(accessToken, 'expired-jwt-token');
            return { ok: false, statusCode: 401, data: { type: 'error', message: 'Token expired' } };
        });
        const badRes = await postJson(server, '/api/v1/auth/msg91/verify-access-token', {
            phone: '9876543210',
            msg91AccessToken: 'expired-jwt-token',
            role: 'Patient',
        });
        assert.equal(badRes.status, 401);
        assert.equal(badRes.body.success, false);
        assert.equal(badRes.body.code, 'MSG91_VERIFICATION_FAILED');

        // 3. Rejected when verified phone from MSG91 does not match requested login phone
        authController._setMsg91VerifyAccessTokenOverride(async () => ({
            ok: true,
            statusCode: 200,
            data: { type: 'success', message: '919999888877' },
        }));
        const mismatchRes = await postJson(server, '/api/v1/auth/msg91/verify-access-token', {
            phone: '9876543210',
            msg91AccessToken: 'other-phone-jwt',
            role: 'Patient',
        });
        assert.equal(mismatchRes.status, 401);
        assert.equal(mismatchRes.body.success, false);

        // 4. Succeeds and creates GS Health session when MSG91 verifyAccessToken confirms type=success
        authController._setMsg91VerifyAccessTokenOverride(async ({ authkey, accessToken }) => {
            assert.equal(authkey, 'server_only_msg91_authkey_123');
            assert.equal(accessToken, 'valid-msg91-jwt');
            return { ok: true, statusCode: 200, data: { type: 'success', message: '919876543210' } };
        });
        const okRes = await postJson(server, '/api/v1/auth/msg91/verify-access-token', {
            phone: '9876543210',
            msg91AccessToken: 'valid-msg91-jwt',
            role: 'Patient',
        });
        assert.equal(okRes.status, 200, JSON.stringify(okRes.body));
        assert.equal(okRes.body.success, true);
        assert.ok(okRes.body.accessToken);
        assert.equal(okRes.body.user.id, dbState.users[0].id);
        assert.equal(JSON.stringify(okRes.body).includes('server_only_msg91_authkey_123'), false, 'Server authkey must never leak in response');

        // 5. Strict portal role isolation still enforced after MSG91 verification
        const clinicMismatchRes = await postJson(server, '/api/v1/auth/msg91/verify-access-token', {
            phone: '9876543210',
            msg91AccessToken: 'valid-msg91-jwt',
            role: 'Clinic',
        });
        assert.equal(clinicMismatchRes.status, 403);

        const adminMismatchRes = await postJson(server, '/api/v1/auth/msg91/verify-access-token', {
            phone: '9876543210',
            msg91AccessToken: 'valid-msg91-jwt',
            role: 'Admin',
        });
        assert.equal(adminMismatchRes.status, 403);
    } finally {
        authController._setMsg91VerifyAccessTokenOverride(null);
        supabaseConfig.supabaseAdmin.from = origFrom;
        if (prevAuthkey !== undefined) process.env.MSG91_AUTHKEY = prevAuthkey; else delete process.env.MSG91_AUTHKEY;
        if (prevDeliveryMode !== undefined) process.env.OTP_DELIVERY_MODE = prevDeliveryMode; else delete process.env.OTP_DELIVERY_MODE;
        await new Promise((resolve) => server.close(resolve));
    }
});
