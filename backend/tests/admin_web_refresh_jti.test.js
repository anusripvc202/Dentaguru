const assert = require('assert');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'staging';
process.env.JWT_SECRET = 'staging_test_jwt_secret_key_at_least_32_chars_long';
process.env.REFRESH_SECRET = 'staging_test_refresh_secret_key_at_least_32_chars';
process.env.OTP_SALT = 'staging_test_otp_salt_value_at_least_32_chars';
process.env.SUPABASE_URL = 'https://ojinzcdldwugpnxrnjcq.supabase.co';
process.env.SUPABASE_ANON_KEY =
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9qaW56Y2RsZHd1Z3BueHJuamNxIiwicm9sZSI6ImFub24ifQ.test';
process.env.SUPABASE_SERVICE_ROLE_KEY =
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9qaW56Y2RsZHd1Z3BueHJuamNxIiwicm9sZSI6InNlcnZpY2Vfcm9sZSJ9.unit_test_dummy_sig';

const { User } = require('../src/models/Schemas');
const authController = require('../src/controllers/authController');

function createMockRes() {
  return {
    statusCode: 200,
    body: null,
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
  };
}

async function runTests() {
  const originalFindById = User.findById;
  const originalFindByIdAndUpdate = User.findByIdAndUpdate;

  try {
    const adminUser = {
      id: '11111111-1111-4111-8111-111111111111',
      role: 'ADMIN',
      status: 'ACTIVE',
      is_deleted: false,
      refresh_tokens: [],
    };

    // 1. Sign a valid initial refresh token and verify two consecutive /auth/refresh rotations
    //    within the same second mint distinct JWT strings and unique jti claims.
    const seedRefresh1 = jwt.sign(
      { id: adminUser.id, jti: 'seed-jti-1' },
      process.env.REFRESH_SECRET,
      { expiresIn: '30d' }
    );
    const seedRefresh2 = jwt.sign(
      { id: adminUser.id, jti: 'seed-jti-2' },
      process.env.REFRESH_SECRET,
      { expiresIn: '30d' }
    );

    // 2. Refresh rotation preserves up to 20 active refresh tokens & strictly rejects revoked tokens
    let storedUser = {
      ...adminUser,
      refresh_tokens: [
        ...Array.from({ length: 18 }, (_, idx) => `legacy-seed-rt-${idx}`),
        seedRefresh1,
        seedRefresh2,
      ],
    };

    User.findById = async (id) => (id === storedUser.id ? { ...storedUser } : null);
    User.findByIdAndUpdate = async (id, patch) => {
      if (id === storedUser.id && Array.isArray(patch.refresh_tokens)) {
        storedUser = { ...storedUser, refresh_tokens: [...patch.refresh_tokens] };
      }
      return { ...storedUser };
    };

    const resRotate1 = createMockRes();
    await authController.refreshToken(
      { body: { refreshToken: seedRefresh1 }, headers: { 'x-client-portal': 'admin_web' } },
      resRotate1
    );

    const resRotate2 = createMockRes();
    await authController.refreshToken(
      { body: { refreshToken: seedRefresh2 }, headers: { 'x-client-portal': 'admin_web' } },
      resRotate2
    );

    assert.strictEqual(resRotate1.statusCode, 200);
    assert.strictEqual(resRotate1.body.success, true);
    assert.strictEqual(resRotate2.statusCode, 200);
    assert.strictEqual(resRotate2.body.success, true);

    assert.notStrictEqual(
      resRotate1.body.accessToken,
      resRotate2.body.accessToken,
      'concurrent same-second accessTokens must be distinct'
    );
    assert.notStrictEqual(
      resRotate1.body.refreshToken,
      resRotate2.body.refreshToken,
      'concurrent same-second refreshTokens must be distinct'
    );

    const decodedAccess1 = jwt.decode(resRotate1.body.accessToken);
    const decodedAccess2 = jwt.decode(resRotate2.body.accessToken);
    const decodedRefresh1 = jwt.decode(resRotate1.body.refreshToken);
    const decodedRefresh2 = jwt.decode(resRotate2.body.refreshToken);

    assert.ok(decodedAccess1 && decodedAccess1.jti, 'accessToken1 must contain jti');
    assert.ok(decodedAccess2 && decodedAccess2.jti, 'accessToken2 must contain jti');
    assert.notStrictEqual(decodedAccess1.jti, decodedAccess2.jti, 'access jti must be unique');
    assert.ok(decodedRefresh1 && decodedRefresh1.jti, 'refreshToken1 must contain jti');
    assert.ok(decodedRefresh2 && decodedRefresh2.jti, 'refreshToken2 must contain jti');
    assert.notStrictEqual(decodedRefresh1.jti, decodedRefresh2.jti, 'refresh jti must be unique');

    assert.strictEqual(storedUser.refresh_tokens.length, 20, 'should retain 20-token rolling window');
    assert.strictEqual(
      storedUser.refresh_tokens.includes(seedRefresh1),
      false,
      'replaced refreshToken1 must be removed'
    );
    assert.strictEqual(
      storedUser.refresh_tokens.includes(seedRefresh2),
      false,
      'replaced refreshToken2 must be removed'
    );
    assert.strictEqual(
      storedUser.refresh_tokens.includes(resRotate1.body.refreshToken),
      true,
      'newly minted refreshToken1 must be persisted'
    );
    assert.strictEqual(
      storedUser.refresh_tokens.includes(resRotate2.body.refreshToken),
      true,
      'newly minted refreshToken2 must be persisted'
    );

    // 3. Replaying replaced refresh token must return 403 REFRESH_TOKEN_REVOKED
    const resReplay = createMockRes();
    await authController.refreshToken(
      { body: { refreshToken: seedRefresh1 }, headers: { 'x-client-portal': 'admin_web' } },
      resReplay
    );
    assert.strictEqual(resReplay.statusCode, 403);
    assert.strictEqual(resReplay.body.code, 'REFRESH_TOKEN_REVOKED');

    // 4. Subsequent refresh with newest rotated token succeeds cleanly
    const resNext = createMockRes();
    await authController.refreshToken(
      {
        body: { refreshToken: resRotate1.body.refreshToken },
        headers: { 'x-client-portal': 'admin_web' },
      },
      resNext
    );
    assert.strictEqual(resNext.statusCode, 200);
    assert.strictEqual(resNext.body.success, true);
    assert.notStrictEqual(resNext.body.accessToken, resRotate1.body.accessToken);

    console.log('✅ All Admin Web Refresh JTI & 20-Token Rotation tests passed!');
  } finally {
    User.findById = originalFindById;
    User.findByIdAndUpdate = originalFindByIdAndUpdate;
  }
}

runTests().catch((err) => {
  console.error('❌ admin_web_refresh_jti.test.js failed:', err);
  process.exit(1);
});
