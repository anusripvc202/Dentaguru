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

    if (!admin.apps.length) {
        console.warn('FCM: Firebase not initialized, skipping notification.');
        return { ok: false, skipped: true, invalidToken: false, reason: 'FIREBASE_NOT_INITIALIZED' };
    }

    const badgeCount = await resolvePushBadgeCount(data);
    const message = buildPushNotificationMessage(deviceToken, title, body, data, badgeCount);

    try {
        const response = await admin.messaging().send(message);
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
const sendMulticastNotification = async (tokens, title, body, data = {}) => {
    if (!tokens || tokens.length === 0) return { successCount: 0, failureCount: 0, invalidTokens: [] };
    if (!admin.apps.length) {
        console.warn('FCM: Firebase not initialized, skipping multicast.');
        return { successCount: 0, failureCount: 0, invalidTokens: [], skipped: true };
    }

    const badgeCount = await resolvePushBadgeCount(data);
    const serializedData = Object.fromEntries(
        Object.entries(data && typeof data === 'object' ? data : {}).map(([k, v]) => [k, String(v)])
    );
    serializedData.unreadCount = String(badgeCount);
    serializedData.badge = String(badgeCount);

    const message = {
        tokens,
        notification: { title, body },
        data: serializedData,
        android: {
            priority: 'high',
            notification: {
                icon: 'ic_launcher',
                color: '#0B41CD',
                sound: 'default',
                channelId: 'dentaguru_high_importance',
                notificationCount: badgeCount,
            },
        },
        apns: { payload: { aps: { sound: 'default', badge: badgeCount } } },
    };

    try {
        const response = await admin.messaging().sendEachForMulticast(message);
        const invalidTokens = [];
        if (Array.isArray(response?.responses)) {
            response.responses.forEach((r, idx) => {
                if (!r.success && isInvalidFcmTokenError(r.error)) {
                    invalidTokens.push(tokens[idx]);
                }
            });
        }
        console.log(`✅ FCM multicast: ${response.successCount} sent, ${response.failureCount} failed.`);
        return { ...response, invalidTokens };
    } catch (err) {
        console.error('❌ FCM multicast error:', err.message);
        return { successCount: 0, failureCount: tokens.length, invalidTokens: [], errorMessage: err.message };
    }
};

module.exports = {
    initializeFirebase,
    sendPushNotification,
    sendMulticastNotification,
    isInvalidFcmTokenError,
    resolvePushBadgeCount,
    buildPushNotificationMessage,
};
