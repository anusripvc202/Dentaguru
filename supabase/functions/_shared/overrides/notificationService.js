// =============================================================================
// GS HEALTH — Edge-Native FCM HTTP v1 Push Notification Service
// Replaces Node-only `firebase-admin` SDK with pure RS256 OAuth2 + FCM v1 REST
// `fetch()` while preserving 100% of existing notificationService.js exports.
// =============================================================================
import crypto from 'node:crypto';
import { Buffer } from 'node:buffer';
import { process } from '../env.js';
import { supabaseAdmin } from './supabase.js';
import deviceTokenHelper from '../core/utils/deviceTokenHelper.js';
const { extractFcmTokens } = deviceTokenHelper;
import { getLazyModule } from '../core/registry.js';

const INVALID_FCM_ERROR_CODES = new Set([
    'messaging/registration-token-not-registered',
    'messaging/invalid-registration-token',
    'messaging/invalid-argument',
    'messaging/mismatched-credential',
    'unregistered',
    'invalid_argument',
    'sender_id_mismatch',
]);

let _cachedServiceAccount = null;
let _cachedAccessToken = null;
let _cachedAccessTokenExpiresAt = 0;
let _messagingOverride = null;
const _recentPushDedupe = new Map();

export function isInvalidFcmTokenError(err) {
    if (!err) return false;
    const code = String(err.code || err.errorInfo?.code || '').trim().toLowerCase();
    if (INVALID_FCM_ERROR_CODES.has(code)) return true;
    const msg = String(err.message || '').toLowerCase();
    return (
        msg.includes('requested entity was not found') ||
        msg.includes('registration token is not a valid') ||
        msg.includes('unregistered') ||
        msg.includes('not registered')
    );
}

function getServiceAccount() {
    if (_cachedServiceAccount) return _cachedServiceAccount;
    const raw = (process.env.FIREBASE_SERVICE_ACCOUNT || '').trim();
    if (!raw) return null;
    try {
        const parsed = JSON.parse(raw);
        if (parsed && parsed.client_email && parsed.private_key && parsed.project_id) {
            _cachedServiceAccount = parsed;
            return parsed;
        }
    } catch (err) {
        console.error('❌ Invalid FIREBASE_SERVICE_ACCOUNT JSON:', err.message);
    }
    return null;
}

export function initializeFirebase() {
    return getServiceAccount();
}

export function setMessagingOverride(overrideObj) {
    _messagingOverride = overrideObj || null;
}

export function isPushMessagingReady() {
    return Boolean(_messagingOverride || getServiceAccount());
}

function base64Url(input) {
    const buf = Buffer.isBuffer(input) ? input : Buffer.from(String(input), 'utf8');
    return buf.toString('base64').replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
}

async function getGoogleOAuthAccessToken(sa) {
    const now = Date.now();
    if (_cachedAccessToken && now < _cachedAccessTokenExpiresAt - 60_000) {
        return _cachedAccessToken;
    }

    const nowSec = Math.floor(now / 1000);
    const header = base64Url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
    const claims = base64Url(
        JSON.stringify({
            iss: sa.client_email,
            scope: 'https://www.googleapis.com/auth/firebase.messaging',
            aud: 'https://oauth2.googleapis.com/token',
            iat: nowSec,
            exp: nowSec + 3600,
        }),
    );
    const signingInput = `${header}.${claims}`;
    const signer = crypto.createSign('RSA-SHA256');
    signer.update(signingInput);
    signer.end();
    const signature = base64Url(signer.sign(sa.private_key));
    const assertion = `${signingInput}.${signature}`;

    const resp = await fetch('https://oauth2.googleapis.com/token', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
            grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
            assertion,
        }),
        signal: AbortSignal.timeout(10_000),
    });
    const json = await resp.json();
    if (!resp.ok || !json.access_token) {
        throw new Error(json.error_description || json.error || `OAuth2 token HTTP ${resp.status}`);
    }

    _cachedAccessToken = json.access_token;
    _cachedAccessTokenExpiresAt = now + (Number(json.expires_in) || 3600) * 1000;
    return _cachedAccessToken;
}

export async function resolvePushBadgeCount(data = {}, countResolver = null) {
    const safeData = data && typeof data === 'object' ? data : {};
    for (const key of ['unreadCount', 'unread_count', 'badge', 'badgeCount', 'badge_count', 'notificationCount']) {
        const raw = safeData[key];
        if (raw !== undefined && raw !== null && String(raw).trim() !== '') {
            const parsed = Number.parseInt(String(raw).trim(), 10);
            if (Number.isFinite(parsed) && parsed >= 0) return parsed;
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
                const schemas = getLazyModule('models/Schemas');
                return schemas?.Notification?.countUnreadForUser
                    ? schemas.Notification.countUnreadForUser(opts)
                    : 1;
            });
            const unread = await resolver({ role: recipientRole, userId: recipientId });
            if (Number.isFinite(unread) && unread > 0) return unread;
        } catch (_) { }
    }
    return 1;
}

export function buildPushNotificationMessage(deviceToken, title, body, data = {}, badgeCount = 1) {
    const safeBadge = Number.isFinite(badgeCount) && badgeCount >= 0 ? Math.floor(badgeCount) : 1;
    const serializedData = Object.fromEntries(
        Object.entries({
            ...(data && typeof data === 'object' ? data : {}),
            unreadCount: String(safeBadge),
            badge: String(safeBadge),
            badgeCount: String(safeBadge),
            click_action: 'FLUTTER_NOTIFICATION_CLICK',
        }).map(([k, v]) => [String(k), v == null ? '' : typeof v === 'object' ? JSON.stringify(v) : String(v)]),
    );

    return {
        token: deviceToken,
        notification: {
            title: String(title || 'GS HEALTH'),
            body: String(body || ''),
        },
        data: serializedData,
        android: {
            priority: 'HIGH',
            notification: {
                channel_id: 'dentaguru_high_importance',
                click_action: 'FLUTTER_NOTIFICATION_CLICK',
                sound: 'default',
                notification_count: safeBadge,
            },
        },
        apns: {
            payload: {
                aps: {
                    badge: safeBadge,
                    sound: 'default',
                },
            },
        },
    };
}

async function sendSingleFcmV1(message) {
    if (_messagingOverride && typeof _messagingOverride.send === 'function') {
        const messageId = await _messagingOverride.send(message);
        return { ok: true, success: true, messageId };
    }

    const sa = getServiceAccount();
    if (!sa) {
        return { ok: false, success: false, skipped: true, code: 'FIREBASE_NOT_INITIALIZED', error: 'FIREBASE_SERVICE_ACCOUNT not configured' };
    }

    const accessToken = await getGoogleOAuthAccessToken(sa);
    const url = `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(sa.project_id)}/messages:send`;
    const resp = await fetch(url, {
        method: 'POST',
        headers: {
            Authorization: `Bearer ${accessToken}`,
            'Content-Type': 'application/json',
        },
        body: JSON.stringify({ message }),
        signal: AbortSignal.timeout(10_000),
    });

    const json = await resp.json().catch(() => ({}));
    if (resp.ok) {
        return { ok: true, success: true, messageId: json.name || 'sent' };
    }

    const fcmErrCode = json?.error?.details?.find((d) => d.errorCode)?.errorCode || json?.error?.status || `HTTP_${resp.status}`;
    const err = new Error(json?.error?.message || `FCM HTTP ${resp.status}`);
    err.code = String(fcmErrCode).toLowerCase();
    throw err;
}

export async function sendPushNotification(deviceToken, title, body, data = {}, options = {}) {
    const cleanToken = String(deviceToken || '').trim();
    if (!cleanToken) return { ok: false, success: false, error: 'Missing device token' };
    if (!isPushMessagingReady()) {
        return { ok: false, success: false, skipped: true, code: 'FIREBASE_NOT_INITIALIZED', error: 'Firebase not configured' };
    }

    const badgeCount = await resolvePushBadgeCount(data, options.countResolver || null);
    const message = buildPushNotificationMessage(cleanToken, title, body, data, badgeCount);
    try {
        return await sendSingleFcmV1(message);
    } catch (err) {
        return {
            ok: false,
            success: false,
            error: err?.message || 'Push send failed',
            errorMessage: err?.message || 'Push send failed',
            code: err?.code,
            errorCode: err?.code || 'FCM_SEND_ERROR',
            invalidToken: isInvalidFcmTokenError(err),
        };
    }
}

export async function sendMulticastNotification(deviceTokens = [], title, body, data = {}, options = {}) {
    const uniqueTokens = [...new Set((deviceTokens || []).map((t) => String(t || '').trim()).filter(Boolean))];
    if (uniqueTokens.length === 0) {
        return { ok: false, success: false, successCount: 0, sentCount: 0, failureCount: 0, invalidTokens: [] };
    }
    if (!isPushMessagingReady()) {
        return { ok: false, success: false, skipped: true, code: 'FIREBASE_NOT_INITIALIZED', successCount: 0, sentCount: 0, failureCount: uniqueTokens.length, invalidTokens: [] };
    }

    const badgeCount = await resolvePushBadgeCount(data, options.countResolver || null);
    const invalidTokens = [];
    let sentCount = 0;
    let failureCount = 0;

    if (_messagingOverride && typeof _messagingOverride.sendEachForMulticast === 'function') {
        const res = await _messagingOverride.sendEachForMulticast({
            tokens: uniqueTokens,
            notification: { title: String(title || 'GS HEALTH'), body: String(body || '') },
            data: buildPushNotificationMessage(uniqueTokens[0], title, body, data, badgeCount).data,
        });
        (res.responses || []).forEach((r, i) => {
            if (r.success) sentCount += 1;
            else {
                failureCount += 1;
                if (isInvalidFcmTokenError(r.error)) invalidTokens.push(uniqueTokens[i]);
            }
        });
        return { ok: sentCount > 0, success: sentCount > 0, successCount: sentCount, sentCount, failureCount, invalidTokens };
    }

    const results = await Promise.allSettled(
        uniqueTokens.map((tok) => sendSingleFcmV1(buildPushNotificationMessage(tok, title, body, data, badgeCount))),
    );
    results.forEach((res, idx) => {
        if (res.status === 'fulfilled' && res.value?.success) {
            sentCount += 1;
        } else {
            failureCount += 1;
            const err = res.status === 'rejected' ? res.reason : res.value;
            if (isInvalidFcmTokenError(err)) invalidTokens.push(uniqueTokens[idx]);
        }
    });

    return { ok: sentCount > 0, success: sentCount > 0, successCount: sentCount, sentCount, failureCount, invalidTokens };
}

export async function collectUserFcmTokens(userIds = []) {
    const rawList = Array.isArray(userIds) ? userIds : [userIds];
    const cleanIds = [...new Set(rawList.map((id) => String(id || '').trim()).filter(Boolean))];
    if (cleanIds.length === 0) return [];
    const tokens = new Set();

    try {
        const { data: users } = await supabaseAdmin
            .from('users')
            .select('id, device_token, status, is_deleted, deleted_at')
            .in('id', cleanIds);
        for (const u of users || []) {
            if (!u || u.is_deleted === true || u.deleted_at) continue;
            const statusUpper = String(u.status || 'ACTIVE').trim().toUpperCase();
            if (['DELETED', 'SUSPENDED', 'INACTIVE', 'DISABLED', 'REJECTED'].includes(statusUpper)) continue;
            for (const t of extractFcmTokens(u)) tokens.add(t);
        }
    } catch (_) { }

    try {
        const { data: sessions } = await supabaseAdmin
            .from('user_device_sessions')
            .select('fcm_token')
            .in('user_id', cleanIds)
            .eq('is_active', true);
        for (const s of sessions || []) {
            if (s.fcm_token) tokens.add(String(s.fcm_token).trim());
        }
    } catch (_) { }

    return [...tokens].filter(Boolean);
}

export async function resolvePushRecipients(notificationRow = {}) {
    const role = String(notificationRow.recipient_role || notificationRow.recipientRole || '').trim();
    const roleLower = role.toLowerCase();
    const recId = String(notificationRow.recipient_id || notificationRow.recipientId || '').trim();
    const userIds = new Set();

    if (recId && !['ALL', 'ALL_ADMINS', 'ALL_CLINICS', 'ALL_COORDINATORS'].includes(recId.toUpperCase())) {
        userIds.add(recId);
        if (roleLower === 'dentist' || roleLower === 'doctor') {
            const { data: d } = await supabaseAdmin.from('dentists').select('user_id').eq('id', recId).maybeSingle();
            if (d?.user_id) userIds.add(String(d.user_id));
        } else if (roleLower === 'clinic' || roleLower === 'clinic_admin') {
            const { data: c } = await supabaseAdmin.from('clinics').select('user_id').eq('id', recId).maybeSingle();
            if (c?.user_id) userIds.add(String(c.user_id));
        }
    } else if (recId.toUpperCase() === 'ALL_ADMINS' || recId.toUpperCase() === 'ALL_COORDINATORS' || roleLower === 'admin' || roleLower === 'main_admin' || roleLower === 'sub-admin' || roleLower === 'coordinator' || roleLower === 'district_coordinator') {
        const { data: admins } = await supabaseAdmin
            .from('users')
            .select('id, role, status, is_deleted, deleted_at');
        const adminRoles = new Set(['admin', 'main_admin', 'mainadmin', 'primary_admin', 'primaryadmin', 'super_admin', 'superadmin']);
        const coordRoles = new Set(['sub-admin', 'subadmin', 'sub_admin', 'coordinator', 'district_coordinator']);
        for (const a of admins || []) {
            if (!a || !a.id || a.is_deleted === true || a.deleted_at) continue;
            const st = String(a.status || 'ACTIVE').trim().toUpperCase();
            if (['DELETED', 'SUSPENDED', 'INACTIVE', 'DISABLED', 'REJECTED'].includes(st)) continue;
            const rl = String(a.role || '').trim().toLowerCase();
            if (adminRoles.has(rl) || coordRoles.has(rl)) {
                userIds.add(String(a.id));
            }
        }
    }

    return [...userIds];
}

export async function dispatchNotificationPush(notificationRow = {}, rawInput = {}) {
    if (!isPushMessagingReady()) return { skipped: true, reason: 'FIREBASE_NOT_INITIALIZED' };

    const recipientUserIds = await resolvePushRecipients(notificationRow);
    if (recipientUserIds.length === 0) return { skipped: true, reason: 'NO_RECIPIENTS' };

    const title = notificationRow.title || rawInput.title || 'GS HEALTH';
    const body = notificationRow.message || rawInput.message || '';
    const notifType = notificationRow.type || rawInput.type || 'GENERAL';
    const recipientRole = notificationRow.recipient_role || rawInput.recipient_role || rawInput.recipientRole || '';
    const baseExtraData = {
        ...(typeof rawInput.data === 'object' && rawInput.data ? rawInput.data : {}),
        ...(typeof notificationRow.data === 'object' && notificationRow.data ? notificationRow.data : {}),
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
    };

    const schemas = getLazyModule('models/Schemas');
    const now = Date.now();
    let totalSent = 0;
    let totalFailed = 0;
    const allInvalidTokens = [];

    for (const uid of recipientUserIds) {
        const dedupeKey = `${uid}|${title}|${body}`;
        const prev = _recentPushDedupe.get(dedupeKey);
        if (prev && now - prev < 10_000) continue;
        _recentPushDedupe.set(dedupeKey, now);

        const tokens = await collectUserFcmTokens([uid]);
        if (tokens.length === 0) continue;

        // Resolve exact per-user unread badge count (accurately subtracting per-user broadcast reads)
        let perUserBadge = 1;
        try {
            if (schemas?.Notification?.countUnreadForUser) {
                const cnt = await schemas.Notification.countUnreadForUser({
                    role: recipientRole,
                    userId: uid,
                });
                if (Number.isFinite(cnt) && cnt > 0) perUserBadge = cnt;
            }
        } catch (_) { }

        const perUserData = {
            ...baseExtraData,
            recipientId: String(uid),
            recipientRole: String(recipientRole),
            unreadCount: String(perUserBadge),
            badge: String(perUserBadge),
            badgeCount: String(perUserBadge),
        };

        const res = await sendMulticastNotification(tokens, title, body, perUserData);
        totalSent += Number(res?.sentCount || res?.successCount || 0);
        totalFailed += Number(res?.failureCount || 0);

        if (Array.isArray(res?.invalidTokens) && res.invalidTokens.length > 0) {
            allInvalidTokens.push(...res.invalidTokens);
            for (const badToken of res.invalidTokens) {
                await schemas?.User?.removeFcmToken?.(uid, badToken).catch(() => { });
            }
        }
    }

    return {
        ok: totalSent > 0,
        success: totalSent > 0,
        sentCount: totalSent,
        successCount: totalSent,
        failureCount: totalFailed,
        invalidTokens: allInvalidTokens,
    };
}

export default {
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
