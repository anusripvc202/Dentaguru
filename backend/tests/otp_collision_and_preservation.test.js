const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const crypto = require('node:crypto');

process.env.NODE_ENV = 'test';
process.env.OTP_DELIVERY_MODE = 'on_screen';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test_jwt_secret_for_otp_collision_fix_32chars';
process.env.REFRESH_SECRET = process.env.REFRESH_SECRET || 'test_refresh_secret_for_otp_collision_fix_32';
process.env.OTP_SALT = process.env.OTP_SALT || 'test_otp_salt_for_otp_collision_fix_32chars';
const TEST_STAGING_KEY = 'test_staging_otp_key_otp_collision_fix_32';
process.env.STAGING_OTP_ACCESS_KEY = TEST_STAGING_KEY;

const app = require('../src/app');
const Schemas = require('../src/models/Schemas');
const { otpStoreService } = require('../src/services/otpStoreService');

function httpRequest(port, method, path, body = null, headers = {}) {
  return new Promise((resolve, reject) => {
    const payload = body ? JSON.stringify(body) : null;
    const req = http.request(
      {
        hostname: '127.0.0.1',
        port,
        path,
        method,
        headers: {
          ...(payload
            ? {
                'Content-Type': 'application/json',
                'Content-Length': Buffer.byteLength(payload),
              }
            : {}),
          ...headers,
        },
      },
      (res) => {
        let raw = '';
        res.on('data', (c) => {
          raw += c;
        });
        res.on('end', () => {
          resolve({
            status: res.statusCode,
            json: raw ? JSON.parse(raw) : {},
          });
        });
      }
    );
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

test('OTP collision prevention, valid OTP preservation on DB error, and role isolation across Patient/Doctor/Clinic/Coordinator/Main Admin', async () => {
  const usersStore = [
    {
      id: '339f745b-2192-4055-abec-d7e4adc6c837',
      name: 'GS HEALTH Admin',
      email: 'user_9281030535@dentaguru.internal', // Simulates stale synthetic email collision BEFORE cleanup
      phone: '8688815861',
      role: 'ADMIN',
      status: 'ACTIVE',
      refresh_tokens: [],
    },
    {
      id: 'sub-admin-1',
      name: 'Coordinator Test',
      email: 'user_9000900002@dentaguru.internal',
      phone: '9000900002',
      role: 'Sub-Admin',
      status: 'ACTIVE',
      refresh_tokens: [],
    },
    {
      id: 'pat-1',
      name: 'Existing Patient',
      email: 'user_9000900003@dentaguru.internal',
      phone: '9000900003',
      role: 'Patient',
      status: 'ACTIVE',
      refresh_tokens: [],
    },
    {
      id: 'doc-1',
      name: 'Dr. Existing',
      email: 'user_9000900004@dentaguru.internal',
      phone: '9000900004',
      role: 'Dentist',
      status: 'ACTIVE',
      refresh_tokens: [],
    },
    {
      id: 'cli-user-1',
      name: 'Existing Clinic',
      email: 'user_9000900005@dentaguru.internal',
      phone: '9000900005',
      role: 'Clinic',
      status: 'ACTIVE',
      refresh_tokens: [],
    },
  ];

  const origFindOne = Schemas.User.findOne;
  const origFindByMobile = Schemas.User.findByMobile;
  const origFindById = Schemas.User.findById;
  const origCreate = Schemas.User.create;
  const origFindByIdAndUpdate = Schemas.User.findByIdAndUpdate;
  const origClinicFindOne = Schemas.Clinic.findOne;
  const origSupabaseClient = otpStoreService.supabaseClient;
  const origForceMemory = otpStoreService.forceMemoryInDev;
  const origSubAdminPerms = Schemas.SubAdminPermission.getPermissionsForUser;
  const origSubAdminDist = Schemas.SubAdminDistrict.getDistrictsForSubAdmin;

  let simulateTransientCreateError = false;

  const otpChallengesStore = new Map();
  otpStoreService.supabaseClient = {
    rpc: async (fnName, params) => {
      if (fnName === 'request_otp_challenge') {
        otpChallengesStore.set(params.p_identifier, {
          hashed_code: params.p_hashed_code,
          attempts: 0,
          max_attempts: params.p_max_attempts || 5,
          used: false,
          expires_at: Date.now() + (params.p_ttl_seconds || 300) * 1000,
        });
        return { data: { allowed: true, status: 200, requestCount: 1 }, error: null };
      }
      if (fnName === 'verify_otp_challenge') {
        const entry = otpChallengesStore.get(params.p_identifier);
        if (!entry || entry.used) {
          return { data: { valid: false, reason: 'NOT_FOUND', message: 'Invalid or expired OTP. Please request a new OTP.' }, error: null };
        }
        if (Date.now() > entry.expires_at) {
          otpChallengesStore.delete(params.p_identifier);
          return { data: { valid: false, reason: 'EXPIRED', message: 'OTP has expired. Please request a new OTP.' }, error: null };
        }
        if (entry.hashed_code !== params.p_incoming_hash) {
          entry.attempts += 1;
          const remaining = entry.max_attempts - entry.attempts;
          return { data: { valid: false, reason: 'INVALID_CODE', remainingAttempts: remaining, message: `Invalid OTP code. ${remaining} attempt(s) remaining.` }, error: null };
        }
        otpChallengesStore.delete(params.p_identifier);
        return { data: { valid: true, reason: 'VERIFIED', message: 'OTP verified successfully.' }, error: null };
      }
      return { data: { allowed: true, status: 200 }, error: null };
    },
    from: (table) => ({
      upsert: async (row) => {
        if (table === 'otp_challenges') {
          otpChallengesStore.set(row.identifier, {
            hashed_code: row.hashed_code,
            attempts: row.attempts || 0,
            max_attempts: row.max_attempts || 5,
            used: Boolean(row.used),
            expires_at: new Date(row.expires_at).getTime(),
          });
        }
        return { error: null };
      },
    }),
  };

  Schemas.User.findOne = async (query = {}) => {
    if (query.id) return usersStore.find((u) => u.id === query.id) || null;
    if (query.email) {
      const target = String(query.email).trim().toLowerCase();
      return usersStore.find((u) => String(u.email || '').toLowerCase() === target) || null;
    }
    if (query.phone) {
      const p10 = Schemas.canonicalPhone10(query.phone);
      return usersStore.find((u) => Schemas.canonicalPhone10(u.phone) === p10) || null;
    }
    return null;
  };
  Schemas.User.findByMobile = async (rawPhone) => {
    const p10 = Schemas.canonicalPhone10(rawPhone);
    return usersStore.find((u) => Schemas.canonicalPhone10(u.phone) === p10) || null;
  };
  Schemas.User.findById = async (id) => usersStore.find((u) => u.id === id) || null;
  Schemas.User.create = async (data) => {
    if (simulateTransientCreateError) {
      throw new Error('Transient simulated database outage');
    }
    const emailLower = String(data.email || '').trim().toLowerCase();
    if (usersStore.some((u) => String(u.email || '').toLowerCase() === emailLower)) {
      throw new Error('duplicate key value violates unique constraint "users_email_key"');
    }
    const created = {
      id: `pat-created-${crypto.randomBytes(3).toString('hex')}`,
      ...data,
      status: data.status || 'ACTIVE',
      refresh_tokens: [],
    };
    usersStore.push(created);
    return created;
  };
  Schemas.User.findByIdAndUpdate = async (id, update) => {
    const idx = usersStore.findIndex((u) => u.id === id);
    if (idx === -1) return null;
    usersStore[idx] = { ...usersStore[idx], ...update };
    return usersStore[idx];
  };
  Schemas.Clinic.findOne = async (query = {}) => {
    if (query.user_id === 'cli-user-1') {
      return {
        id: 'cli-1',
        user_id: 'cli-user-1',
        clinic_name: 'Existing Clinic',
        clinic_address: 'Banjara Hills',
        city: 'Hyderabad',
        pincode: '500034',
        departments: ['General Medicine'],
      };
    }
    return null;
  };
  Schemas.SubAdminPermission.getPermissionsForUser = async () => ['overview'];
  Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async () => [];

  const server = http.createServer(app);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  try {
    // 1. Wrong OTP never passes and is not restored
    const reqWrong = await httpRequest(
      port,
      'POST',
      '/api/v1/auth/otp/request',
      { phone: '9281030535' },
      { 'x-staging-otp-key': TEST_STAGING_KEY }
    );
    assert.strictEqual(reqWrong.status, 200);
    assert.strictEqual(reqWrong.json.isAdmin, false);

    const badVerify = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
      phone: '9281030535',
      code: '000000',
      role: 'Patient',
      autoCreatePatient: true,
    });
    assert.strictEqual(badVerify.status, 400);
    assert.strictEqual(badVerify.json.success, false);

    // 2. Old Main Admin number 9281030535 cannot log into Admin Portal
    const oldAdminReq = await httpRequest(
      port,
      'POST',
      '/api/v1/auth/otp/request',
      { phone: '9281030535', portal: 'admin_web' },
      { Origin: 'http://localhost:5174' }
    );
    assert.strictEqual(oldAdminReq.status, 403);
    assert.strictEqual(oldAdminReq.json.code, 'ADMIN_WEB_ROLE_REQUIRED');

    // 3. Transient DB error during account creation preserves the valid OTP for immediate retry
    simulateTransientCreateError = true;
    const transientFail = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
      phone: '9281030535',
      code: reqWrong.json.otp,
      role: 'Patient',
      autoCreatePatient: true,
    });
    assert.strictEqual(transientFail.status, 500);
    assert.strictEqual(transientFail.json.success, false);

    // 4. Retry with the SAME valid OTP succeeds and resolves synthetic-email collision cleanly
    simulateTransientCreateError = false;
    const retrySuccess = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
      phone: '9281030535',
      code: reqWrong.json.otp,
      role: 'Patient',
      autoCreatePatient: true,
    });
    assert.strictEqual(retrySuccess.status, 200);
    assert.strictEqual(retrySuccess.json.success, true);
    assert.strictEqual(retrySuccess.json.isNewPatient, true);
    assert.strictEqual(retrySuccess.json.user.phone, '9281030535');
    assert.strictEqual(retrySuccess.json.user.role, 'Patient');
    assert.notStrictEqual(retrySuccess.json.user.email, 'user_9281030535@dentaguru.internal');

    // Admin row remained completely intact
    const adminRow = usersStore.find((u) => u.id === '339f745b-2192-4055-abec-d7e4adc6c837');
    assert.strictEqual(adminRow.phone, '8688815861');
    assert.strictEqual(adminRow.role, 'ADMIN');

    // 5. Verify new Main Admin (8688815861), Patient, Doctor, Clinic, and Coordinator logins
    const roleCases = [
      { phone: '8688815861', role: 'Admin', expectedRole: 'ADMIN', expectedId: '339f745b-2192-4055-abec-d7e4adc6c837', portal: 'admin_web' },
      { phone: '9000900002', role: 'Sub-Admin', expectedRole: 'Sub-Admin', expectedId: 'sub-admin-1', portal: 'admin_web' },
      { phone: '9000900003', role: 'Patient', expectedRole: 'Patient', expectedId: 'pat-1' },
      { phone: '9000900004', role: 'Dentist', expectedRole: 'Dentist', expectedId: 'doc-1' },
      { phone: '9000900005', role: 'Clinic', expectedRole: 'Clinic', expectedId: 'cli-user-1' },
    ];

    for (const tc of roleCases) {
      const otpReq = await httpRequest(
        port,
        'POST',
        '/api/v1/auth/otp/request',
        { phone: tc.phone, ...(tc.portal ? { portal: tc.portal } : {}) },
        tc.portal ? { Origin: 'http://localhost:5174' } : { 'x-staging-otp-key': TEST_STAGING_KEY }
      );
      assert.strictEqual(otpReq.status, 200, `OTP request failed for ${tc.role}`);
      const otpVer = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
        phone: tc.phone,
        code: otpReq.json.otp,
        role: tc.role,
      });
      assert.strictEqual(otpVer.status, 200, `OTP verify failed for ${tc.role}`);
      assert.strictEqual(otpVer.json.user.id, tc.expectedId);
      assert.strictEqual(otpVer.json.user.role, tc.expectedRole);
      assert.ok(otpVer.json.accessToken);
    }

    // No duplicate accounts for 9281030535
    const rows92 = usersStore.filter((u) => Schemas.canonicalPhone10(u.phone) === '9281030535');
    assert.strictEqual(rows92.length, 1);
  } finally {
    await new Promise((resolve) => server.close(resolve));
    Schemas.User.findOne = origFindOne;
    Schemas.User.findByMobile = origFindByMobile;
    Schemas.User.findById = origFindById;
    Schemas.User.create = origCreate;
    Schemas.User.findByIdAndUpdate = origFindByIdAndUpdate;
    Schemas.Clinic.findOne = origClinicFindOne;
    Schemas.SubAdminPermission.getPermissionsForUser = origSubAdminPerms;
    Schemas.SubAdminDistrict.getDistrictsForSubAdmin = origSubAdminDist;
    otpStoreService.supabaseClient = origSupabaseClient;
    otpStoreService.forceMemoryInDev = origForceMemory;
  }
});
