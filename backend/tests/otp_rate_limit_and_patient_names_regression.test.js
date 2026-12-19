/**
 * Regression Tests: OTP Rate Limit Metadata, Missing Patient Names, and Legacy Restorations
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://mock.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'mock_anon_key_for_unit_tests';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'mock_service_key_for_unit_tests';
process.env.JWT_SECRET = 'test_otp_patient_name_jwt_secret_123';
process.env.REFRESH_SECRET = 'test_otp_patient_name_refresh_secret_123';
process.env.OTP_DELIVERY_MODE = 'on_screen';
process.env.STAGING_OTP_ACCESS_KEY = 'staging-test-key-xyz';
process.env.ON_SCREEN_OTP_ALLOWLIST = '9063663180,9876543210';

const Schemas = require('../src/models/Schemas');
const { User, ChatMessage, District, SubAdminDistrict, MedicalRecord } = Schemas;
const {
    otpStoreService,
    localOtpMap,
    localLimitMap,
    normalizeKey,
} = require('../src/services/otpStoreService');
const realtimeTokenService = require('../src/services/realtimeTokenService');
const authController = require('../src/controllers/authController');
const districtController = require('../src/controllers/districtController');
const recordController = require('../src/controllers/recordController');
const { authenticateJWT } = require('../src/middleware/auth');

function requestJson(baseUrl, method, routePath, body = null, headers = {}) {
    return new Promise((resolve, reject) => {
        const payload = body ? JSON.stringify(body) : null;
        const req = http.request(`${baseUrl}${routePath}`, {
            method,
            headers: {
                ...(payload ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) } : {}),
                ...headers,
            },
        }, (res) => {
            let data = '';
            res.on('data', (c) => { data += c; });
            res.on('end', () => {
                let json = {};
                try {
                    json = data ? JSON.parse(data) : {};
                } catch (_) {
                    json = { raw: data };
                }
                resolve({ status: res.statusCode, body: json });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('otpStoreService returns exact remainingSeconds on local RATE_LIMIT and COOLDOWN', async () => {
    const uniquePhone = `999${Date.now().toString().slice(-7)}`;
    localOtpMap.clear();
    localLimitMap.clear();
    const origForceMemory = otpStoreService.forceMemoryInDev;
    const origMode = process.env.OTP_DELIVERY_MODE;
    otpStoreService.forceMemoryInDev = true;
    delete process.env.OTP_DELIVERY_MODE;

    try {
        const first = await otpStoreService.requestAndStoreOtp(uniquePhone, '111111');
        assert.strictEqual(first.allowed, true);

        const immediateSecond = await otpStoreService.requestAndStoreOtp(uniquePhone, '222222');
        assert.strictEqual(immediateSecond.allowed, false);
        assert.strictEqual(immediateSecond.reason, 'COOLDOWN');
        assert.ok(Number.isFinite(immediateSecond.remainingSeconds) && immediateSecond.remainingSeconds >= 1);

        const localRateLimitPhone = `888${Date.now().toString().slice(-7)}`;
        const cleanKey = normalizeKey(localRateLimitPhone);
        const now = Date.now();
        localLimitMap.set(cleanKey, {
            windowStart: now - 300_000,
            lastRequestedAt: now - 60_000,
            requestCount: 5,
        });
        const sixth = await otpStoreService.checkRateLimit(localRateLimitPhone);
        assert.strictEqual(sixth.allowed, false);
        assert.strictEqual(sixth.reason, 'RATE_LIMIT');
        assert.strictEqual(sixth.status, 429);
        assert.ok(Number.isFinite(sixth.remainingSeconds) && sixth.remainingSeconds > 0);
    } finally {
        otpStoreService.forceMemoryInDev = origForceMemory;
        if (origMode !== undefined) {
            process.env.OTP_DELIVERY_MODE = origMode;
        }
    }
});

test('authController requestOTP and forgotPassword return 429 remainingSeconds & never throw ReferenceError', async () => {
    const app = express();
    app.use(express.json());
    app.post('/auth/otp/request', authController.requestOTP);
    app.post('/auth/forgot-password', authController.forgotPassword);

    const origFindOne = User.findOne;
    const origRequestAndStoreOtp = otpStoreService.requestAndStoreOtp;

    User.findOne = async () => ({
        id: 'pat-otp-1',
        name: 'QA Patient',
        phone: '+919063663180',
        email: 'qa@gs.in',
        role: 'Patient',
        status: 'ACTIVE',
    });
    otpStoreService.requestAndStoreOtp = async () => ({
        allowed: false,
        status: 429,
        reason: 'RATE_LIMIT',
        remainingSeconds: 420,
        message: 'Too many OTP requests. Please wait 15 minutes before requesting again.',
    });

    const server = await new Promise((resolve) => {
        const s = app.listen(0, () => resolve(s));
    });

    try {
        const port = server.address().port;
        const baseUrl = `http://127.0.0.1:${port}`;
        const headers = { 'x-staging-otp-key': 'staging-test-key-xyz' };

        const otpRes = await requestJson(baseUrl, 'POST', '/auth/otp/request', { phone: '9063663180' }, headers);
        assert.strictEqual(otpRes.status, 429);
        assert.strictEqual(otpRes.body.reason, 'RATE_LIMIT');
        assert.strictEqual(otpRes.body.code, 'OTP_RATE_LIMIT');
        assert.strictEqual(otpRes.body.remainingSeconds, 420);
        assert.strictEqual(otpRes.body.retryAfterSeconds, 420);

        const forgotRes = await requestJson(baseUrl, 'POST', '/auth/forgot-password', { phone: '9063663180' }, headers);
        assert.strictEqual(forgotRes.status, 429);
        assert.strictEqual(forgotRes.body.reason, 'RATE_LIMIT');
        assert.strictEqual(forgotRes.body.remainingSeconds, 420);
    } finally {
        User.findOne = origFindOne;
        otpStoreService.requestAndStoreOtp = origRequestAndStoreOtp;
        await new Promise((r) => server.close(r));
    }
});

test('ChatMessage _assembleConversations sanitizes CHAT_/PATIENT_ and UUIDs without leaking fake names', async () => {
    const uuidRoom = 'a1b2c3d4-e5f6-4789-9012-abcdef123456';
    const convs = await ChatMessage._assembleConversations(
        [
            {
                id: 'msg-1',
                room_id: `CHAT_${uuidRoom}`,
                sender_id: 'doc-u1',
                sender_role: 'Doctor',
                receiver_id: uuidRoom,
                receiver_role: 'Patient',
                message: 'Hello',
                created_at: new Date().toISOString(),
            },
            {
                id: 'msg-2',
                room_id: 'PATIENT_Ramesh_Kumar',
                sender_id: 'pat-ramesh',
                sender_role: 'Patient',
                receiver_id: 'doc-u1',
                receiver_role: 'Doctor',
                message: 'Hi',
                created_at: new Date().toISOString(),
            },
        ],
        { id: 'admin-1', role: 'ADMIN' },
        true,
        'ADMIN',
        'ADMIN'
    );

    const normalizedUuidRoom = `CHAT_${uuidRoom}`.toUpperCase().replace(/-/g, '_');
    const uuidConv = convs.find((c) => String(c.roomId || '').toUpperCase().replace(/-/g, '_') === normalizedUuidRoom);
    assert.ok(uuidConv);
    assert.strictEqual(uuidConv.patientName, 'Patient Consultation');

    const namedConv = convs.find((c) => String(c.roomId || '').toUpperCase() === 'PATIENT_RAMESH_KUMAR');
    assert.ok(namedConv);
    assert.strictEqual(namedConv.patientName, 'Ramesh Kumar');
});

test('recordController getPatientRecords & realtimeTokenService preserve patient names and roles', async () => {
    assert.strictEqual(realtimeTokenService.normalizeRealtimeAppRole('coordinator'), 'SUB_ADMIN');
    assert.strictEqual(realtimeTokenService.normalizeRealtimeAppRole('district_coordinator'), 'SUB_ADMIN');
    assert.strictEqual(realtimeTokenService.normalizeRealtimeAppRole('main_admin'), 'ADMIN');

    const origMedFind = MedicalRecord.find;
    const origUserFindById = User.findById;
    const origUserFind = User.find;
    const origGetDistricts = SubAdminDistrict.getDistrictsForSubAdmin;
    const origDistrictFindById = District.findById;
    const origResolveSubDistrict = District.resolveDistrictFromLocation;

    const app = express();
    app.use(express.json());
    app.get('/records', authenticateJWT, recordController.getPatientRecords);

    const adminToken = jwt.sign({ id: 'admin-1', role: 'ADMIN' }, process.env.JWT_SECRET);

    User.findById = async (id) => {
        if (id === 'admin-1') return { id: 'admin-1', name: 'Main Admin', role: 'ADMIN', status: 'ACTIVE' };
        if (id === 'pat-99') return { id: 'pat-99', name: 'Sita Sharma', phone: '9000099999', role: 'Patient', status: 'ACTIVE' };
        return null;
    };
    MedicalRecord.find = async () => [
        {
            id: 'rec-99',
            patient_id: 'pat-99',
            patient_name: 'Patient',
            diagnosis: 'Dental Caries',
            notes: JSON.stringify({ patientName: 'Patient', title: 'Checkup', doctorName: 'Dr. Anand' }),
            created_at: new Date().toISOString(),
        },
    ];

    const server = await new Promise((resolve) => {
        const s = app.listen(0, () => resolve(s));
    });

    try {
        const port = server.address().port;
        const baseUrl = `http://127.0.0.1:${port}`;
        const recRes = await requestJson(
            baseUrl,
            'GET',
            '/records?patientId=pat-99',
            null,
            { Authorization: `Bearer ${adminToken}` }
        );
        assert.strictEqual(recRes.status, 200);
        assert.strictEqual(recRes.body.records.length, 1);
        assert.strictEqual(recRes.body.records[0].patientName, 'Sita Sharma');
        assert.strictEqual(recRes.body.records[0].patient_name, 'Sita Sharma');
    } finally {
        MedicalRecord.find = origMedFind;
        User.findById = origUserFindById;
        User.find = origUserFind;
        SubAdminDistrict.getDistrictsForSubAdmin = origGetDistricts;
        District.findById = origDistrictFindById;
        District.resolveDistrictFromLocation = origResolveSubDistrict;
        await new Promise((r) => server.close(r));
    }
});
