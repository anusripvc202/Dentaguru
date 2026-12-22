const admin = require('firebase-admin');

// Initialize Firebase Admin SDK using service account credentials from env
// In production: set FIREBASE_SERVICE_ACCOUNT env var as a JSON string of your
// Firebase service account key downloaded from Firebase Console > Project Settings > Service Accounts
let firebaseApp;

const INVALID_FCM_ERROR_CODES = new Set([
    'messaging/registration-token-not-registered',
    'messaging/invalid-registration-token',
    'messaging/invalid-argument',
    'messaging/mismatched-credential',
]);

function isInvalidFcmTokenError(err) {
    if (!err) return false;
    const code = String(err.code || err.errorInfo?.code || '').trim().toLowerCase();
    if (INVALID_FCM_ERROR_CODES.has(code)) return true;
    const msg = String(err.message || '').toLowerCase();
    return msg.includes('requested entity was not found') ||
        msg.includes('registration token is not a valid') ||
        msg.includes('not registered');
}

const initializeFirebase = () => {
    if (firebaseApp) return firebaseApp;

    try {
        const serviceAccount = process.env.FIREBASE_SERVICE_ACCOUNT
            ? JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT)
            : null;

        if (serviceAccount) {
            firebaseApp = admin.initializeApp({
                credential: admin.credential.cert(serviceAccount),
            });
            console.log('✅ Firebase Admin SDK initialized successfully.');
        } else {
            console.warn('⚠️  FIREBASE_SERVICE_ACCOUNT env not set. FCM notifications will be disabled.');
        }
    } catch (err) {
        console.error('❌ Firebase Admin initialization error:', err.message);
    }

    return firebaseApp;
};

/**
 * Resolves the numeric badge count to attach to an outbound FCM push.
 * Prefers an explicit `unreadCount`/`badge` in `data`, otherwise queries the
 * recipient's actual unread notification count from the DB when recipient
 * metadata is present, and guarantees at least 1 for a newly delivered alert.
 * @param {object} data
 * @param {Function|null} countResolver
 * @returns {Promise<number>}
 */
const resolvePushBadgeCount = async (data = {}, countResolver = null) => {
    const safeData = data && typeof data === 'object' ? data : {};
    for (const key of ['unreadCount', 'unread_count', 'badge', 'badgeCount', 'badge_count', 'notificationCount']) {
        const raw = safeData[key];
        if (raw !== undefined && raw !== null && String(raw).trim() !== '') {
            const parsed = Number.parseInt(String(raw).trim(), 10);
            if (Number.isFinite(parsed) && parsed >= 0) {
                return parsed;
            }
        }
    }

    const recipientId = String(
        safeData.recipientId ?? safeData.recipient_id ?? safeData.userId ?? safeData.user_id ?? ''
    ).trim();
    const recipientRole = String(
        safeData.recipientRole ?? safeData.recipient_role ?? safeData.role ?? ''
    ).trim();

    if (recipientId || recipientRole) {
        try {
            const resolver = countResolver || (async (opts) => {
                const { Notification } = require('../models/Schemas');
                return Notification.countUnreadForUser(opts);
            });
            const unread = await resolver({ role: recipientRole, userId: recipientId });
            if (Number.isFinite(unread) && unread > 0) {
                return unread;
            }
        } catch (_) {
            // Fall through safely to default count = 1 for incoming push
        }
    }

    return 1;
};

/**
 * Builds an FCM message payload with Android `notificationCount` and APNs `badge`
 * synchronized to the recipient's unread count.
 */
const buildPushNotificationMessage = (deviceToken, title, body, data = {}, badgeCount = 1) => {
    const safeBadge = Number.isFinite(badgeCount) && badgeCount >= 0 ? Math.floor(badgeCount) : 1;
    const serializedData = Object.fromEntries(
        Object.entries(data && typeof data === 'object' ? data : {}).map(([k, v]) => [k, String(v)])
    );
    serializedData.unreadCount = String(safeBadge);
    serializedData.badge = String(safeBadge);
    serializedData.badgeCount = String(safeBadge);
    if (!serializedData.click_action) {
        serializedData.click_action = 'FLUTTER_NOTIFICATION_CLICK';
    }
    if (!serializedData.clickAction) {
        serializedData.clickAction = 'FLUTTER_NOTIFICATION_CLICK';
    }

    return {
        token: deviceToken,
        notification: { title, body },
        data: serializedData,
        android: {
            priority: 'high',
            notification: {
                icon: 'ic_launcher',
                color: '#0B41CD',
                sound: 'default',
                channelId: 'dentaguru_high_importance',
                clickAction: 'FLUTTER_NOTIFICATION_CLICK',
                notificationPriority: 'PRIORITY_HIGH',
                visibility: 'PUBLIC',
                defaultSound: true,
                defaultVibrateTimings: true,
                notificationCount: safeBadge,
            },
        },
        apns: {
            payload: {
                aps: {
                    sound: 'default',
                    badge: safeBadge,
                    contentAvailable: true,
                },
            },
        },
    };
};

/**
 * Send a Firebase Cloud Messaging (FCM) push notification to a single device.
 * Returns a structured delivery result `{ ok, skipped, invalidToken, messageId, errorCode, errorMessage }`.
 * @param {string} deviceToken - FCM registration token stored on the user document
 * @param {string} title       - Notification title
 * @param {string} body        - Notification body text
 * @param {object} data        - Optional key-value data payload
 */
const sendPushNotification = async (deviceToken, title, body, data = {}) => {
    if (!deviceToken) {
        console.log('FCM: No device token provided, skipping notification.');
        return { ok: false, skipped: true, invalidToken: false, reason: 'NO_DEVICE_TOKEN' };
    }

    const messaging = getActiveMessagingClient();
    if (!messaging) {
        console.warn('FCM: Firebase not initialized, skipping notification.');
        return { ok: false, skipped: true, invalidToken: false, reason: 'FIREBASE_NOT_INITIALIZED' };
    }

    const badgeCount = await resolvePushBadgeCount(data);
    const message = buildPushNotificationMessage(deviceToken, title, body, data, badgeCount);

    try {
        const response = await messaging.send(message);
        console.log(`✅ FCM notification sent. Message ID: ${response}`);
        return { ok: true, skipped: false, invalidToken: false, messageId: response };
    } catch (err) {
        const invalidToken = isInvalidFcmTokenError(err);
        const errorCode = err?.code || err?.errorInfo?.code || 'FCM_SEND_ERROR';
        console.error('❌ FCM send error:', err.message);
        return {
            ok: false,
            skipped: false,
            invalidToken,
            errorCode,
            errorMessage: err.message,
        };
    }
};

/**
 * Send FCM to multiple device tokens at once (multicast).
 * @param {string[]} tokens - Array of FCM device tokens
 * @param {string} title
 * @param {string} body
 * @param {object} data
 */
let _messagingOverride = null;
const _recentPushDedupe = new Map();
const PUSH_DEDUPE_WINDOW_MS = 10000;

const setMessagingOverride = (messagingClient) => {
    _messagingOverride = messagingClient || null;
};

const getActiveMessagingClient = (opts = {}) => {
    if (opts && opts.messaging) return opts.messaging;
    if (_messagingOverride) return _messagingOverride;
    if (admin.apps.length > 0 && typeof admin.messaging === 'function') {
        return admin.messaging();
    }
    return null;
};

const isPushMessagingReady = (opts = {}) => Boolean(getActiveMessagingClient(opts));

const sendMulticastNotification = async (tokens, title, body, data = {}, opts = {}) => {
    const cleanTokens = Array.from(
        new Set(
            (Array.isArray(tokens) ? tokens : [])
                .map((t) => (typeof t === 'string' ? t.trim() : ''))
                .filter((t) => t.length >= 10 && !t.startsWith('{'))
        )
    );
    if (cleanTokens.length === 0) return { successCount: 0, failureCount: 0, invalidTokens: [] };
    const messaging = getActiveMessagingClient(opts);
    if (!messaging) {
        console.warn('FCM: Firebase not initialized, skipping multicast.');
        return { successCount: 0, failureCount: 0, invalidTokens: [], skipped: true };
    }

    const badgeCount = await resolvePushBadgeCount(data);
    const serializedData = Object.fromEntries(
        Object.entries(data && typeof data === 'object' ? data : {})
            .filter(([, v]) => v !== undefined && v !== null)
            .map(([k, v]) => [k, String(v)])
    );
    serializedData.unreadCount = String(badgeCount);
    serializedData.badge = String(badgeCount);
    serializedData.badgeCount = String(badgeCount);
    if (!serializedData.clickAction) {
        serializedData.clickAction = 'FLUTTER_NOTIFICATION_CLICK';
    }
    if (!serializedData.click_action) {
        serializedData.click_action = 'FLUTTER_NOTIFICATION_CLICK';
    }

    const message = {
        tokens: cleanTokens,
        notification: { title: String(title || 'GS Health'), body: String(body || '') },
        data: serializedData,
        android: {
            priority: 'high',
            notification: {
                icon: 'ic_launcher',
                color: '#0B41CD',
                sound: 'default',
                channelId: 'dentaguru_high_importance',
                clickAction: 'FLUTTER_NOTIFICATION_CLICK',
                notificationPriority: 'PRIORITY_HIGH',
                visibility: 'PUBLIC',
                defaultSound: true,
                defaultVibrateTimings: true,
                notificationCount: badgeCount,
            },
        },
        apns: {
            payload: {
                aps: {
                    sound: 'default',
                    badge: badgeCount,
                    contentAvailable: true,
                },
            },
        },
    };

    try {
        let response;
        if (typeof messaging.sendEachForMulticast === 'function') {
            response = await messaging.sendEachForMulticast(message);
        } else if (typeof messaging.send === 'function') {
            const perToken = await Promise.all(
                cleanTokens.map(async (tok) => {
                    try {
                        const msgId = await messaging.send({
                            token: tok,
                            notification: message.notification,
                            data: message.data,
                            android: message.android,
                            apns: message.apns,
                        });
                        return { success: true, messageId: msgId };
                    } catch (err) {
                        return { success: false, error: err };
                    }
                })
            );
            response = {
                successCount: perToken.filter((r) => r.success).length,
                failureCount: perToken.filter((r) => !r.success).length,
                responses: perToken,
            };
        } else {
            return { successCount: 0, failureCount: 0, invalidTokens: [], skipped: true };
        }
        const invalidTokens = [];
        if (Array.isArray(response?.responses)) {
            response.responses.forEach((r, idx) => {
                if (!r.success && isInvalidFcmTokenError(r.error)) {
                    invalidTokens.push(cleanTokens[idx]);
                }
            });
        }
        console.log(`✅ FCM multicast: ${response.successCount} sent, ${response.failureCount} failed.`);
        return { ...response, invalidTokens };
    } catch (err) {
        console.error('❌ FCM multicast error:', err.message);
        return { successCount: 0, failureCount: cleanTokens.length, invalidTokens: [], errorMessage: err.message };
    }
};

const _isUuidLike = (val) => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(val || '').trim());

const collectUserFcmTokens = async (userId, deps = {}) => {
    const cleanUid = String(userId || '').trim();
    if (!cleanUid) return [];
    const { extractFcmTokens } = require('../utils/deviceTokenHelper');
    const supabaseClient = deps.supabaseAdmin || require('../config/supabase').supabaseAdmin;
    const tokenSet = new Set();

    try {
        const usersTable = supabaseClient.from('users');
        if (usersTable && typeof usersTable.select === 'function') {
            const { data: userRow } = await usersTable
                .select('id, device_token, status, is_deleted, deleted_at')
                .eq('id', cleanUid)
                .maybeSingle();
            if (userRow) {
                const statusUpper = String(userRow.status || 'ACTIVE').trim().toUpperCase();
                if (userRow.is_deleted === true || Boolean(userRow.deleted_at) || ['DELETED', 'SUSPENDED', 'INACTIVE', 'DISABLED', 'REJECTED'].includes(statusUpper)) {
                    return [];
                }
                for (const tok of extractFcmTokens(userRow)) {
                    tokenSet.add(tok);
                }
            }
        }
    } catch (_) {}

    try {
        const sessTable = supabaseClient.from('user_device_sessions');
        if (sessTable && typeof sessTable.select === 'function') {
            const sel = sessTable.select('fcm_token, is_active, revoked_at, expires_at');
            if (sel && typeof sel.eq === 'function') {
                const nowIso = new Date().toISOString();
                let q = sel.eq('user_id', cleanUid);
                if (typeof q.eq === 'function') q = q.eq('is_active', true);
                if (typeof q.is === 'function') q = q.is('revoked_at', null);
                if (typeof q.gt === 'function') q = q.gt('expires_at', nowIso);
                const { data: sessRows } = await q;
                if (Array.isArray(sessRows)) {
                    for (const row of sessRows) {
                        const tok = typeof row?.fcm_token === 'string' ? row.fcm_token.trim() : '';
                        if (tok.length >= 10 && !tok.startsWith('{')) {
                            tokenSet.add(tok);
                        }
                    }
                }
            }
        }
    } catch (_) {}

    return Array.from(tokenSet);
};

const resolvePushRecipients = async ({ recipientRole, recipientId, extraData = {} }, deps = {}) => {
    const cleanRole = String(recipientRole || 'Patient').trim();
    const roleLower = cleanRole.toLowerCase();
    const cleanId = String(recipientId || '').trim();
    if (!cleanId) return [];

    const supabaseClient = deps.supabaseAdmin || require('../config/supabase').supabaseAdmin;
    const recipientMap = new Map();
    const addRecipient = (userId, roleLabel, extra = {}) => {
        const uid = String(userId || '').trim();
        if (!uid || uid.toUpperCase() === 'ALL' || uid.toUpperCase() === 'ALL_ADMINS' || uid.toUpperCase() === 'ALL_CLINICS') {
            return;
        }
        if (!recipientMap.has(uid)) {
            recipientMap.set(uid, { userId: uid, roleLabel, ...extra });
        }
    };

    if (roleLower === 'patient') {
        addRecipient(cleanId, 'Patient');
        return Array.from(recipientMap.values());
    }

    if (roleLower === 'dentist' || roleLower === 'doctor') {
        try {
            const dentTable = supabaseClient.from('dentists');
            if (dentTable && typeof dentTable.select === 'function') {
                const sel = dentTable.select('id, user_id');
                if (_isUuidLike(cleanId) && typeof sel.or === 'function') {
                    const { data: docRows } = await sel.or(`id.eq.${cleanId},user_id.eq.${cleanId}`).limit(2);
                    const doc = Array.isArray(docRows) && docRows[0] ? docRows[0] : null;
                    if (doc?.user_id) {
                        addRecipient(doc.user_id, 'Dentist', { dentistId: String(doc.id || cleanId) });
                        return Array.from(recipientMap.values());
                    }
                } else if (typeof sel.eq === 'function') {
                    const { data: doc } = await sel.eq('id', cleanId).maybeSingle();
                    if (doc?.user_id) {
                        addRecipient(doc.user_id, 'Dentist', { dentistId: String(doc.id || cleanId) });
                        return Array.from(recipientMap.values());
                    }
                }
            }
        } catch (_) {}
        addRecipient(cleanId, 'Dentist');
        return Array.from(recipientMap.values());
    }

    if (roleLower === 'clinic' || roleLower === 'clinic_admin') {
        try {
            const clinicTable = supabaseClient.from('clinics');
            if (clinicTable && typeof clinicTable.select === 'function') {
                if (cleanId.toUpperCase() === 'ALL_CLINICS' || cleanId.toUpperCase() === 'ALL') {
                    const { data: clinicRows } = await clinicTable.select('id, user_id, status');
                    for (const row of Array.isArray(clinicRows) ? clinicRows : []) {
                        if (row?.user_id && String(row.status || 'APPROVED').toUpperCase() !== 'REJECTED') {
                            addRecipient(row.user_id, 'Clinic', { clinicId: String(row.id) });
                        }
                    }
                    return Array.from(recipientMap.values());
                }
                const sel = clinicTable.select('id, user_id');
                if (_isUuidLike(cleanId) && typeof sel.or === 'function') {
                    const { data: clinicRows } = await sel.or(`id.eq.${cleanId},user_id.eq.${cleanId}`).limit(2);
                    const clinic = Array.isArray(clinicRows) && clinicRows[0] ? clinicRows[0] : null;
                    if (clinic?.user_id) {
                        addRecipient(clinic.user_id, 'Clinic', { clinicId: String(clinic.id || cleanId) });
                        return Array.from(recipientMap.values());
                    }
                } else if (typeof sel.eq === 'function') {
                    const { data: clinic } = await sel.eq('id', cleanId).maybeSingle();
                    if (clinic?.user_id) {
                        addRecipient(clinic.user_id, 'Clinic', { clinicId: String(clinic.id || cleanId) });
                        return Array.from(recipientMap.values());
                    }
                }
            }
        } catch (_) {}
        addRecipient(cleanId, 'Clinic');
        return Array.from(recipientMap.values());
    }

    // Admin / Sub-Admin / Coordinator
    if (cleanId.toUpperCase() === 'ALL_ADMINS' || cleanId.toUpperCase() === 'ALL') {
        const targetDistrictId = String(extraData?.districtId || extraData?.district_id || '').trim();
        const targetDistrictName = String(extraData?.district || extraData?.districtName || '').trim().toLowerCase();
        try {
            const usersTable = supabaseClient.from('users');
            if (usersTable && typeof usersTable.select === 'function') {
                const { data: userRows } = await usersTable.select('id, role, status, is_deleted, deleted_at');
                const adminRoles = new Set(['admin', 'main_admin', 'mainadmin', 'primary_admin', 'primaryadmin', 'super_admin', 'superadmin']);
                const coordRoles = new Set(['sub-admin', 'subadmin', 'sub_admin', 'coordinator', 'district_coordinator']);
                const eligibleCoordIds = [];
                for (const u of Array.isArray(userRows) ? userRows : []) {
                    if (!u || !u.id || u.is_deleted === true || u.deleted_at) continue;
                    const st = String(u.status || 'ACTIVE').trim().toUpperCase();
                    if (['DELETED', 'SUSPENDED', 'INACTIVE', 'DISABLED', 'REJECTED'].includes(st)) continue;
                    const rl = String(u.role || '').trim().toLowerCase();
                    if (adminRoles.has(rl)) {
                        addRecipient(u.id, 'Admin');
                    } else if (coordRoles.has(rl)) {
                        eligibleCoordIds.push(String(u.id));
                    }
                }
                if (eligibleCoordIds.length > 0 && (targetDistrictId || targetDistrictName)) {
                    try {
                        const { SubAdminDistrict } = require('../models/Schemas');
                        for (const cid of eligibleCoordIds) {
                            const dList = await SubAdminDistrict.getDistrictsForSubAdmin(cid).catch(() => []);
                            const matched = (Array.isArray(dList) ? dList : []).some((d) => {
                                const did = String(d?.district_id || d?.id || '').trim();
                                const dname = String(d?.district_name || d?.name || '').trim().toLowerCase();
                                return (targetDistrictId && did === targetDistrictId) ||
                                    (targetDistrictName && dname && (dname === targetDistrictName || dname.includes(targetDistrictName)));
                            });
                            if (matched) addRecipient(cid, 'Sub-Admin');
                        }
                    } catch (_) {}
                } else if (eligibleCoordIds.length > 0 && (roleLower === 'sub-admin' || roleLower === 'coordinator')) {
                    for (const cid of eligibleCoordIds) {
                        addRecipient(cid, 'Sub-Admin');
                    }
                }
            }
        } catch (_) {}
        return Array.from(recipientMap.values());
    }

    addRecipient(cleanId, cleanRole);
    return Array.from(recipientMap.values());
};

const _pruneRecentPushDedupe = (nowMs) => {
    if (_recentPushDedupe.size < 200) return;
    for (const [key, ts] of _recentPushDedupe.entries()) {
        if ((nowMs - ts) > PUSH_DEDUPE_WINDOW_MS) {
            _recentPushDedupe.delete(key);
        }
    }
};

const dispatchNotificationPush = async (notificationRow, rawInput = {}, opts = {}) => {
    if (!notificationRow || rawInput?.skipPush === true || notificationRow.read === true) {
        return { ok: false, skipped: true, reason: 'SKIPPED', recipientCount: 0, sentCount: 0 };
    }
    if (!isPushMessagingReady(opts)) {
        return { ok: false, skipped: true, reason: 'FIREBASE_NOT_INITIALIZED', recipientCount: 0, sentCount: 0 };
    }

    const extraData = {
        ...(rawInput?.data && typeof rawInput.data === 'object' ? rawInput.data : {}),
        ...(notificationRow?.data && typeof notificationRow.data === 'object' ? notificationRow.data : {}),
    };
    const recipients = await resolvePushRecipients(
        {
            recipientRole: notificationRow.recipient_role || rawInput.recipient_role || rawInput.recipientRole || 'Patient',
            recipientId: notificationRow.recipient_id || rawInput.recipient_id || rawInput.recipientId,
            extraData,
        },
        opts
    );

    if (recipients.length === 0) {
        return { ok: false, skipped: true, reason: 'NO_RECIPIENTS', recipientCount: 0, sentCount: 0 };
    }

    const Schemas = require('../models/Schemas');
    const NotificationModel = opts.NotificationModel || Schemas.Notification;
    const UserModel = opts.UserModel || Schemas.User;
    const title = String(notificationRow.title || rawInput.title || 'GS Health').trim() || 'GS Health';
    const body = String(notificationRow.message || rawInput.message || '').trim();
    const notifType = String(notificationRow.type || rawInput.type || 'general').trim();
    const nowMs = Date.now();
    _pruneRecentPushDedupe(nowMs);

    let sentCount = 0;
    let invalidTokensPruned = 0;
    const dispatchedUserIds = [];

    for (const rec of recipients) {
        const dedupeKey = `${rec.userId}|${title}|${body}`;
        const prevTs = _recentPushDedupe.get(dedupeKey);
        if (prevTs && (nowMs - prevTs) < PUSH_DEDUPE_WINDOW_MS && opts.disableDedupe !== true) {
            continue;
        }
        _recentPushDedupe.set(dedupeKey, nowMs);

        const tokens = await collectUserFcmTokens(rec.userId, opts);
        if (tokens.length === 0) continue;

        let badgeCount = 1;
        try {
            const rawCount = await NotificationModel.countUnreadForUser(rec.userId, rec.roleLabel);
            badgeCount = Number.isFinite(rawCount) && rawCount > 0 ? rawCount : 1;
        } catch (_) {
            badgeCount = 1;
        }

        const pushData = {
            ...extraData,
            ...(rec.dentistId && !extraData.dentistId ? { dentistId: rec.dentistId } : {}),
            ...(rec.clinicId && !extraData.clinicId ? { clinicId: rec.clinicId } : {}),
            ...(notificationRow.id ? { notificationId: String(notificationRow.id) } : {}),
            ...(notificationRow.referral_id || rawInput.referral_id || rawInput.referralId
                ? { referralId: String(notificationRow.referral_id || rawInput.referral_id || rawInput.referralId) }
                : {}),
            ...(notificationRow.appointment_id || rawInput.appointment_id || rawInput.appointmentId
                ? { appointmentId: String(notificationRow.appointment_id || rawInput.appointment_id || rawInput.appointmentId) }
                : {}),
            ...(notificationRow.request_id || rawInput.request_id || rawInput.requestId
                ? { requestId: String(notificationRow.request_id || rawInput.request_id || rawInput.requestId) }
                : {}),
            type: notifType,
            recipientId: rec.userId,
            recipientRole: rec.roleLabel,
            badgeCount: String(badgeCount),
            unreadCount: String(badgeCount),
            clickAction: 'FLUTTER_NOTIFICATION_CLICK',
            click_action: 'FLUTTER_NOTIFICATION_CLICK',
        };

        const sendRes = await sendMulticastNotification(tokens, title, body, pushData, opts);
        sentCount += Number(sendRes?.successCount || 0);
        if (Number(sendRes?.successCount || 0) > 0) {
            dispatchedUserIds.push(rec.userId);
        }

        if (Array.isArray(sendRes?.invalidTokens) && sendRes.invalidTokens.length > 0 && UserModel?.removeFcmToken) {
            for (const badToken of sendRes.invalidTokens) {
                try {
                    await UserModel.removeFcmToken(rec.userId, badToken);
                    invalidTokensPruned += 1;
                } catch (_) {}
            }
        }
    }

    return {
        ok: sentCount > 0,
        recipientCount: recipients.length,
        sentCount,
        invalidTokensPruned,
        dispatchedUserIds,
    };
};

module.exports = {
    initializeFirebase,
    sendPushNotification,
    sendMulticastNotification,
    isInvalidFcmTokenError,
    resolvePushBadgeCount,
    buildPushNotificationMessage,
    setMessagingOverride,
    isPushMessagingReady,
    collectUserFcmTokens,
    resolvePushRecipients,
    dispatchNotificationPush,
};
