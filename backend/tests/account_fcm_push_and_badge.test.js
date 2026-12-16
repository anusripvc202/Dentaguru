const { describe, it, beforeEach, afterEach } = require('node:test');
const assert = require('node:assert');

process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://ojinzcdldwugpnxrnjcq.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';

const { supabaseAdmin } = require('../src/config/supabase');
const Schemas = require('../src/models/Schemas');
const authController = require('../src/controllers/authController');
const notificationService = require('../src/services/notificationService');
const { extractFcmTokens, parseDeviceTokenPayload } = require('../src/utils/deviceTokenHelper');

function buildInMemorySupabaseMock(db) {
    return (table) => {
        const state = {
            filters: [],
            updatePayload: null,
            insertPayload: null,
        };

        const applyFilters = (rows) => {
            return rows.filter((row) => {
                return state.filters.every((f) => {
                    const val = row[f.col];
                    if (f.op === 'eq') return String(val ?? '') === String(f.val ?? '');
                    if (f.op === 'neq') return String(val ?? '') !== String(f.val ?? '');
                    if (f.op === 'is') {
                        return f.val === null ? (val === null || val === undefined) : val === f.val;
                    }
                    if (f.op === 'gt') {
                        return String(val ?? '') > String(f.val ?? '');
                    }
                    if (f.op === 'ilike') {
                        const needle = String(f.val || '').replace(/%/g, '').toLowerCase();
                        return String(val ?? '').toLowerCase().includes(needle);
                    }
                    if (f.op === 'or') {
                        const parts = String(f.val || '').split(',').map((s) => s.trim()).filter(Boolean);
                        return parts.some((expr) => {
                            const [col, op, ...rest] = expr.split('.');
                            const target = rest.join('.');
                            if (op === 'eq') return String(row[col] ?? '') === target;
                            return false;
                        });
                    }
                    return true;
                });
            });
        };

        const execute = () => {
            const rows = db[table] || [];
            if (state.insertPayload) {
                const inserted = Array.isArray(state.insertPayload) ? state.insertPayload : [state.insertPayload];
                const saved = inserted.map((r) => ({
                    id: r.id || `${table}-${rows.length + 1}`,
                    created_at: r.created_at || new Date().toISOString(),
                    ...r,
                }));
                rows.push(...saved);
                return { data: Array.isArray(state.insertPayload) ? saved : saved[0], error: null };
            }
            if (state.updatePayload) {
                const matched = applyFilters(rows);
                for (const m of matched) {
                    Object.assign(m, state.updatePayload);
                }
                return { data: matched.map((m) => ({ ...m })), error: null };
            }
            const matched = applyFilters(rows).map((m) => ({ ...m }));
            return { data: matched, error: null };
        };

        const chain = {
            select() { return chain; },
            insert(payload) { state.insertPayload = payload; return chain; },
            update(payload) { state.updatePayload = payload; return chain; },
            eq(col, val) { state.filters.push({ op: 'eq', col, val }); return chain; },
            neq(col, val) { state.filters.push({ op: 'neq', col, val }); return chain; },
            is(col, val) { state.filters.push({ op: 'is', col, val }); return chain; },
            gt(col, val) { state.filters.push({ op: 'gt', col, val }); return chain; },
            ilike(col, val) { state.filters.push({ op: 'ilike', col, val }); return chain; },
            or(expr) { state.filters.push({ op: 'or', val: expr }); return chain; },
            order() { return chain; },
            limit() { return chain; },
            maybeSingle() {
                const res = execute();
                const first = Array.isArray(res.data) ? (res.data[0] || null) : res.data;
                return Promise.resolve({ data: first, error: res.error });
            },
            single() {
                const res = execute();
                const first = Array.isArray(res.data) ? (res.data[0] || null) : res.data;
                return Promise.resolve({ data: first, error: res.error });
            },
            then(resolve, reject) {
                return Promise.resolve(execute()).then(resolve, reject);
            },
        };
        return chain;
    };
}

describe('Account-Based FCM Push Routing, Detachment & App Badge Synchronization', () => {
    let origFrom;
    let origCountUnread;
    let origGetDistricts;
    let db;
    let sentMessages;

    beforeEach(() => {
        origFrom = supabaseAdmin.from;
        origCountUnread = Schemas.Notification.countUnreadForUser;
        origGetDistricts = Schemas.SubAdminDistrict.getDistrictsForSubAdmin;

        sentMessages = [];
        db = {
            users: [
                {
                    id: '11111111-1111-4111-8111-111111111101',
                    role: 'Patient',
                    name: 'Pat One',
                    status: 'ACTIVE',
                    is_deleted: false,
                    device_token: JSON.stringify({
                        city: 'Hyderabad',
                        fcmToken: 'fcm_shared_device_token_123456',
                        fcmTokens: ['fcm_shared_device_token_123456'],
                    }),
                },
                {
                    id: '22222222-2222-4222-8222-222222222202',
                    role: 'Dentist',
                    name: 'Dr. Ravi',
                    status: 'ACTIVE',
                    is_deleted: false,
                    device_token: JSON.stringify({
                        fcmToken: 'fcm_doctor_phone_1_abcdefgh',
                        fcmTokens: ['fcm_doctor_phone_1_abcdefgh', 'fcm_doctor_tablet_2_abcdefgh'],
                    }),
                },
                {
                    id: '33333333-3333-4333-8333-333333333303',
                    role: 'Clinic',
                    name: 'Apollo Dental Owner',
                    status: 'ACTIVE',
                    is_deleted: false,
                    device_token: JSON.stringify({
                        fcmToken: 'fcm_clinic_device_token_123456',
                        fcmTokens: ['fcm_clinic_device_token_123456'],
                    }),
                },
                {
                    id: '44444444-4444-4444-8444-444444444404',
                    role: 'ADMIN',
                    name: 'Main Admin',
                    status: 'ACTIVE',
                    is_deleted: false,
                    device_token: JSON.stringify({
                        fcmToken: 'fcm_admin_device_token_123456',
                        fcmTokens: ['fcm_admin_device_token_123456'],
                    }),
                },
                {
                    id: '55555555-5555-4555-8555-555555555505',
                    role: 'SUB-ADMIN',
                    name: 'Hyderabad Coordinator',
                    status: 'ACTIVE',
                    is_deleted: false,
                    device_token: JSON.stringify({
                        fcmToken: 'fcm_coord_hyd_token_123456',
                        fcmTokens: ['fcm_coord_hyd_token_123456'],
                    }),
                },
                {
                    id: '66666666-6666-4666-8666-666666666606',
                    role: 'SUB-ADMIN',
                    name: 'Warangal Coordinator',
                    status: 'ACTIVE',
                    is_deleted: false,
                    device_token: JSON.stringify({
                        fcmToken: 'fcm_coord_wgl_token_123456',
                        fcmTokens: ['fcm_coord_wgl_token_123456'],
                    }),
                },
            ],
            dentists: [
                {
                    id: 'dddddddd-dddd-4ddd-8ddd-ddddddddddd1',
                    user_id: '22222222-2222-4222-8222-222222222202',
                    name: 'Dr. Ravi',
                },
            ],
            clinics: [
                {
                    id: 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1',
                    user_id: '33333333-3333-4333-8333-333333333303',
                    clinic_name: 'Apollo Dental',
                    status: 'APPROVED',
                },
            ],
            user_device_sessions: [
                {
                    id: 'sess-pat-1',
                    user_id: '11111111-1111-4111-8111-111111111101',
                    fcm_token: 'fcm_shared_device_token_123456',
                    is_active: true,
                    revoked_at: null,
                    expires_at: new Date(Date.now() + 86400000).toISOString(),
                },
            ],
            notifications: [],
        };

        supabaseAdmin.from = buildInMemorySupabaseMock(db);
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async (uid) => {
            if (uid === '55555555-5555-4555-8555-555555555505') {
                return [{ district_id: 'dist-hyd-uuid', district_name: 'Hyderabad' }];
            }
            if (uid === '66666666-6666-4666-8666-666666666606') {
                return [{ district_id: 'dist-wgl-uuid', district_name: 'Warangal' }];
            }
            return [];
        };

        notificationService.setMessagingOverride({
            async sendEachForMulticast(msg) {
                sentMessages.push(msg);
                return {
                    successCount: msg.tokens.length,
                    failureCount: 0,
                    responses: msg.tokens.map(() => ({ success: true, messageId: 'm-ok' })),
                };
            },
        });
    });

    afterEach(() => {
        supabaseAdmin.from = origFrom;
        Schemas.Notification.countUnreadForUser = origCountUnread;
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = origGetDistricts;
        notificationService.setMessagingOverride(null);
    });

    it('1. Account switch on same device detaches FCM token from previous user and routes only to new user', async () => {
        // Patient initially owns fcm_shared_device_token_123456; now Doctor logs in with the SAME physical device token
        await Schemas.User.updateFcmToken(
            '22222222-2222-4222-8222-222222222202',
            'fcm_shared_device_token_123456'
        );

        const patUser = db.users.find((u) => u.id === '11111111-1111-4111-8111-111111111101');
        const docUser = db.users.find((u) => u.id === '22222222-2222-4222-8222-222222222202');

        assert.deepStrictEqual(extractFcmTokens(patUser), []);
        assert.strictEqual(parseDeviceTokenPayload(patUser.device_token).city, 'Hyderabad');
        assert.strictEqual(db.user_device_sessions[0].fcm_token, null);
        assert.ok(extractFcmTokens(docUser).includes('fcm_shared_device_token_123456'));

        // Creating a notification for Patient must deliver 0 pushes
        Schemas.Notification.countUnreadForUser = async () => 3;
        const patRes = await notificationService.dispatchNotificationPush(
            {
                id: 'notif-pat-1',
                recipient_role: 'Patient',
                recipient_id: patUser.id,
                title: 'Patient Alert',
                message: 'For patient only',
                type: 'appointment_confirmed',
                read: false,
            },
            {},
            { disableDedupe: true }
        );
        assert.strictEqual(patRes.sentCount, 0);
        assert.strictEqual(sentMessages.length, 0);

        // Creating a notification for Doctor (via dentists.id) resolves dentists.user_id and sends to Doctor's devices
        const docRes = await notificationService.dispatchNotificationPush(
            {
                id: 'notif-doc-1',
                recipient_role: 'Dentist',
                recipient_id: 'dddddddd-dddd-4ddd-8ddd-ddddddddddd1',
                title: 'Doctor Alert',
                message: 'New referral waiting',
                type: 'NEW_REFERRAL',
                referral_id: 'ref-99',
                read: false,
            },
            {},
            { disableDedupe: true }
        );
        assert.strictEqual(docRes.sentCount, 3);
        assert.strictEqual(sentMessages.length, 1);
        assert.strictEqual(sentMessages[0].data.recipientId, docUser.id);
        assert.strictEqual(sentMessages[0].data.dentistId, 'dddddddd-dddd-4ddd-8ddd-ddddddddddd1');
        assert.strictEqual(sentMessages[0].data.referralId, 'ref-99');
        assert.strictEqual(sentMessages[0].android.notification.notificationCount, 3);
    });

    it('2. Logout detaches FCM token for Patient without sessionId while preserving profile metadata', async () => {
        const req = {
            user: { id: '11111111-1111-4111-8111-111111111101', role: 'Patient' },
            body: { fcmToken: 'fcm_shared_device_token_123456' },
            headers: {},
        };
        let statusCode = 200;
        let jsonBody = null;
        const res = {
            status(code) { statusCode = code; return this; },
            json(body) { jsonBody = body; return this; },
        };

        await authController.logoutCurrentDevice(req, res);

        assert.strictEqual(statusCode, 200);
        assert.strictEqual(jsonBody.success, true);
        assert.strictEqual(jsonBody.fcmDetached, true);

        const patUser = db.users.find((u) => u.id === '11111111-1111-4111-8111-111111111101');
        assert.deepStrictEqual(extractFcmTokens(patUser), []);
        assert.strictEqual(parseDeviceTokenPayload(patUser.device_token).city, 'Hyderabad');
    });

    it('3. Clinic, Main Admin, and District-Scoped Coordinator notifications route strictly to authorized accounts', async () => {
        Schemas.Notification.countUnreadForUser = async (uid) => (uid.startsWith('444') ? 6 : 2);

        // Clinic notification targeted by clinic UUID resolves clinic owner user_id
        const clinicRes = await notificationService.dispatchNotificationPush(
            {
                id: 'notif-clinic-1',
                recipient_role: 'Clinic',
                recipient_id: 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1',
                title: 'Clinic Referral',
                message: 'New clinic referral received',
                type: 'clinic_new_referral',
                read: false,
            },
            {},
            { disableDedupe: true }
        );
        assert.strictEqual(clinicRes.sentCount, 1);
        assert.strictEqual(sentMessages[0].tokens[0], 'fcm_clinic_device_token_123456');
        assert.strictEqual(sentMessages[0].data.clinicId, 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1');

        // District-scoped ALL_ADMINS request notifies Main Admin + Hyderabad Coordinator, NOT Warangal Coordinator
        sentMessages.length = 0;
        const adminRes = await notificationService.dispatchNotificationPush(
            {
                id: 'notif-admin-1',
                recipient_role: 'Admin',
                recipient_id: 'ALL_ADMINS',
                title: 'New Consultation Request',
                message: 'Patient in Hyderabad needs specialist',
                type: 'problem_request',
                data: { requestId: 'req-hyd-1', districtId: 'dist-hyd-uuid', district: 'Hyderabad' },
                read: false,
            },
            {},
            { disableDedupe: true }
        );
        assert.strictEqual(adminRes.sentCount, 2);
        const targetTokens = sentMessages.flatMap((m) => m.tokens);
        assert.ok(targetTokens.includes('fcm_admin_device_token_123456'));
        assert.ok(targetTokens.includes('fcm_coord_hyd_token_123456'));
        assert.ok(!targetTokens.includes('fcm_coord_wgl_token_123456'));
        const adminMsg = sentMessages.find((m) => m.tokens.includes('fcm_admin_device_token_123456'));
        assert.strictEqual(adminMsg.android.notification.notificationCount, 6);
        assert.strictEqual(adminMsg.data.requestId, 'req-hyd-1');
    });

    it('4. Prunes expired/invalid FCM tokens while keeping valid sibling devices active', async () => {
        Schemas.Notification.countUnreadForUser = async () => 1;
        notificationService.setMessagingOverride({
            async sendEachForMulticast(msg) {
                sentMessages.push(msg);
                return {
                    successCount: 1,
                    failureCount: 1,
                    responses: [
                        { success: true, messageId: 'ok-1' },
                        { success: false, error: { code: 'messaging/registration-token-not-registered' } },
                    ],
                };
            },
        });

        const res = await notificationService.dispatchNotificationPush(
            {
                id: 'notif-prune-1',
                recipient_role: 'Dentist',
                recipient_id: '22222222-2222-4222-8222-222222222202',
                title: 'Test Prune',
                message: 'Verify partial token cleanup',
                type: 'appointment_request',
                read: false,
            },
            {},
            { disableDedupe: true }
        );

        assert.strictEqual(res.invalidTokensPruned, 1);
        const docUser = db.users.find((u) => u.id === '22222222-2222-4222-8222-222222222202');
        assert.deepStrictEqual(extractFcmTokens(docUser), ['fcm_doctor_phone_1_abcdefgh']);
    });

    it('5. Deduplicates simultaneous clinicId & clinicUserId pushes and returns FIREBASE_NOT_INITIALIZED cleanly when unconfigured', async () => {
        Schemas.Notification.countUnreadForUser = async () => 2;

        // First call sends to Apollo Dental owner
        await notificationService.dispatchNotificationPush({
            id: 'notif-dup-a',
            recipient_role: 'Clinic',
            recipient_id: 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1',
            title: 'Duplicate Guard Referral',
            message: 'Same alert for clinic entity and user',
            type: 'clinic_new_referral',
            read: false,
        });
        // Second call addressing clinic user directly with same title + message within dedupe window must be suppressed
        await notificationService.dispatchNotificationPush({
            id: 'notif-dup-b',
            recipient_role: 'Clinic',
            recipient_id: '33333333-3333-4333-8333-333333333303',
            title: 'Duplicate Guard Referral',
            message: 'Same alert for clinic entity and user',
            type: 'clinic_new_referral',
            read: false,
        });
        assert.strictEqual(sentMessages.length, 1);

        notificationService.setMessagingOverride(null);
        const uninitRes = await notificationService.dispatchNotificationPush({
            id: 'notif-uninit',
            recipient_role: 'Patient',
            recipient_id: '11111111-1111-4111-8111-111111111101',
            title: 'Safe Skip',
            message: 'Should skip when Firebase Admin is unconfigured',
            read: false,
        });
        assert.strictEqual(uninitRes.ok, false);
        assert.strictEqual(uninitRes.skipped, true);
        assert.strictEqual(uninitRes.reason, 'FIREBASE_NOT_INITIALIZED');
    });
});
