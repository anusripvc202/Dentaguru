// Auto-ported from backend/src/services/deviceSessionService.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from 'node:crypto';
import __dep_1 from '../config/supabase.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "crypto": return __dep_0;
    case "../config/supabase": return __dep_1;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in services/deviceSessionService`);
  }
}

const crypto = require('crypto');
const { supabaseAdmin } = require('../config/supabase');

const SESSION_TABLE = 'user_device_sessions';
const DEFAULT_SESSION_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days (matches refresh token TTL)
const LAST_ACTIVE_THROTTLE_MS = 2 * 60 * 1000; // 2 minutes throttle for last_active_at updates
const VALID_DEVICE_TYPES = new Set(['mobile', 'tablet', 'desktop', 'web', 'unknown']);

/**
 * Computes a one-way SHA-256 hex digest of a refresh token.
 * Raw refresh tokens are NEVER stored in PostgreSQL or logged.
 */
function hashRefreshToken(rawToken) {
    return crypto
        .createHash('sha256')
        .update(String(rawToken || '').trim())
        .digest('hex');
}

function generateSessionId() {
    if (typeof crypto.randomUUID === 'function') {
        return crypto.randomUUID();
    }
    const bytes = crypto.randomBytes(16);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const hex = bytes.toString('hex');
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

function isTableUnavailableError(error) {
    if (!error) return false;
    const code = String(error.code || '').toUpperCase();
    const msg = String(error.message || '').toLowerCase();
    return (
        code === '42P01' ||
        code === 'PGRST205' ||
        msg.includes('does not exist') ||
        msg.includes('could not find the table') ||
        msg.includes('schema cache') ||
        msg.includes('relation "public.user_device_sessions"') ||
        msg.includes('relation "user_device_sessions"')
    );
}

function clampString(val, maxLen, fallback = '') {
    const clean = String(val ?? '').replace(/[\r\n\t]+/g, ' ').trim();
    if (!clean) return fallback;
    return clean.length > maxLen ? clean.slice(0, maxLen) : clean;
}

function parseUserAgentSummary(rawUa) {
    const ua = String(rawUa || '');
    const lower = ua.toLowerCase();
    if (!lower) {
        return { deviceName: 'Unknown Device', deviceType: 'unknown', platform: 'unknown' };
    }

    let platform = 'unknown';
    let deviceType = 'unknown';
    if (lower.includes('android')) {
        platform = 'android';
        deviceType = lower.includes('tablet') || (lower.includes('android') && !lower.includes('mobile') && lower.includes('safari'))
            ? 'tablet'
            : 'mobile';
    } else if (lower.includes('ipad')) {
        platform = 'ios';
        deviceType = 'tablet';
    } else if (lower.includes('iphone') || lower.includes('ios')) {
        platform = 'ios';
        deviceType = 'mobile';
    } else if (lower.includes('windows')) {
        platform = 'windows';
        deviceType = 'desktop';
    } else if (lower.includes('mac os') || lower.includes('macintosh')) {
        platform = 'macos';
        deviceType = 'desktop';
    } else if (lower.includes('linux')) {
        platform = 'linux';
        deviceType = 'desktop';
    }

    let browser = '';
    if (lower.includes('edg/')) browser = 'Edge';
    else if (lower.includes('chrome/') && !lower.includes('edg/')) browser = 'Chrome';
    else if (lower.includes('firefox/')) browser = 'Firefox';
    else if (lower.includes('safari/') && !lower.includes('chrome/')) browser = 'Safari';
    else if (lower.includes('dart/')) browser = 'GS Health App';

    const platformLabelMap = {
        android: 'Android',
        ios: 'iOS',
        windows: 'Windows',
        macos: 'macOS',
        linux: 'Linux',
        web: 'Web',
        unknown: 'Device',
    };
    const pLabel = platformLabelMap[platform] || 'Device';
    const deviceName = browser
        ? (browser === 'GS Health App' ? `${pLabel} ${deviceType === 'tablet' ? 'Tablet' : 'Mobile'}` : `${browser} on ${pLabel}`)
        : `${pLabel} ${deviceType === 'unknown' ? 'Device' : deviceType.charAt(0).toUpperCase() + deviceType.slice(1)}`;

    return { deviceName, deviceType, platform };
}

function extractClientIp(req) {
    if (!req) return null;
    const xff = req.headers?.['x-forwarded-for'];
    if (typeof xff === 'string' && xff.trim()) {
        return clampString(xff.split(',')[0], 64, null) || null;
    }
    const direct = req.ip || req.socket?.remoteAddress || '';
    return clampString(direct, 64, '') || null;
}

/**
 * Extracts and sanitizes device metadata from request body & headers.
 */
function extractDeviceContext(req, bodyOverride = null) {
    const body = bodyOverride || req?.body || {};
    const headers = req?.headers || {};
    const ua = clampString(headers['user-agent'] || body.userAgent || '', 300, '');
    const uaParsed = parseUserAgentSummary(ua);

    const rawDeviceId = body.deviceId || body.device_id || headers['x-device-id'] || '';
    const deviceId = clampString(rawDeviceId, 128, '') || `dev_${crypto.randomBytes(12).toString('hex')}`;

    const rawDeviceName = body.deviceName || body.device_name || headers['x-device-name'] || '';
    const deviceName = clampString(rawDeviceName, 120, '') || uaParsed.deviceName;

    const rawType = String(body.deviceType || body.device_type || headers['x-device-type'] || uaParsed.deviceType || 'unknown')
        .trim()
        .toLowerCase();
    const deviceType = VALID_DEVICE_TYPES.has(rawType) ? rawType : 'unknown';

    const rawPlatform = String(body.platform || body.devicePlatform || headers['x-device-platform'] || uaParsed.platform || 'unknown')
        .trim()
        .toLowerCase();
    const platform = clampString(rawPlatform, 40, 'unknown');

    const appVersion = clampString(body.appVersion || body.app_version || headers['x-app-version'] || '', 40, '') || null;
    const ipAddress = extractClientIp(req);

    return {
        deviceId,
        deviceName,
        deviceType,
        platform,
        appVersion,
        userAgent: ua || null,
        ipAddress,
    };
}

/**
 * Formats a database session row for API responses.
 * Strictly strips sensitive fields (`refresh_token_hash`, `fcm_token`).
 */
function formatSafeDeviceSession(row, currentSessionId = null) {
    if (!row) return null;
    const id = String(row.id || '').trim();
    return {
        id,
        deviceId: String(row.device_id || '').trim(),
        deviceName: String(row.device_name || 'Unknown Device').trim(),
        deviceType: String(row.device_type || 'unknown').trim(),
        platform: String(row.platform || 'unknown').trim(),
        appVersion: row.app_version || null,
        ipAddress: row.ip_address || null,
        isActive: row.is_active === true && !row.revoked_at,
        createdAt: row.created_at || null,
        lastActiveAt: row.last_active_at || row.created_at || null,
        expiresAt: row.expires_at || null,
        isCurrentDevice: Boolean(currentSessionId && id && id === String(currentSessionId).trim()),
    };
}

const deviceSessionService = {
    hashRefreshToken,
    generateSessionId,
    isTableUnavailableError,
    extractDeviceContext,
    formatSafeDeviceSession,

    /**
     * Creates a new independent device session row without revoking any existing sessions.
     */
    async createSession({
        sessionId,
        userId,
        userRole,
        refreshToken,
        deviceContext,
        fcmToken = null,
        ttlMs = DEFAULT_SESSION_TTL_MS,
    }) {
        const cleanSid = String(sessionId || generateSessionId()).trim();
        const cleanUid = String(userId || '').trim();
        const cleanRole = String(userRole || 'DOCTOR').trim().toUpperCase();
        const cleanRt = String(refreshToken || '').trim();
        if (!cleanUid || !cleanRt) {
            return { ok: false, status: 400, code: 'INVALID_SESSION_INPUT', message: 'User ID and refresh token are required.' };
        }

        const nowIso = new Date().toISOString();
        const expiresAtIso = new Date(Date.now() + ttlMs).toISOString();
        const ctx = deviceContext || extractDeviceContext(null, {});
        const cleanFcm = typeof fcmToken === 'string' && fcmToken.trim() && !fcmToken.trim().startsWith('{')
            ? fcmToken.trim()
            : null;

        const payload = {
            id: cleanSid,
            user_id: cleanUid,
            user_role: cleanRole,
            device_id: ctx.deviceId,
            device_name: ctx.deviceName,
            device_type: ctx.deviceType,
            platform: ctx.platform,
            app_version: ctx.appVersion,
            user_agent: ctx.userAgent,
            ip_address: ctx.ipAddress,
            refresh_token_hash: hashRefreshToken(cleanRt),
            fcm_token: cleanFcm,
            is_active: true,
            created_at: nowIso,
            last_active_at: nowIso,
            expires_at: expiresAtIso,
            revoked_at: null,
            revoked_reason: null,
        };

        try {
            if (cleanFcm) {
                const sessTable = supabaseAdmin.from(SESSION_TABLE);
                if (sessTable && typeof sessTable.update === 'function') {
                    await sessTable
                        .update({ fcm_token: null })
                        .eq('fcm_token', cleanFcm)
                        .neq('user_id', cleanUid);
                }
            }
        } catch (_) {}

        try {
            const tableQuery = supabaseAdmin.from(SESSION_TABLE);
            if (!tableQuery || typeof tableQuery.insert !== 'function') {
                return {
                    ok: false,
                    tableMissing: true,
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Device session store is not configured in this test environment.',
                };
            }
            const { data, error } = await tableQuery
                .insert([payload])
                .select('id, user_id, user_role, device_id, device_name, device_type, platform, app_version, ip_address, is_active, created_at, last_active_at, expires_at, revoked_at')
                .single();

            if (error) {
                if (isTableUnavailableError(error)) {
                    return {
                        ok: false,
                        tableMissing: true,
                        status: 503,
                        code: 'SESSION_STORE_UNAVAILABLE',
                        message: 'Device session store is not yet initialized (Migration 10 pending).',
                    };
                }
                return {
                    ok: false,
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Unable to create device session.',
                };
            }

            return {
                ok: true,
                session: formatSafeDeviceSession(data, cleanSid),
                rawSession: data,
            };
        } catch (err) {
            return {
                ok: false,
                tableMissing: isTableUnavailableError(err),
                status: 503,
                code: 'SESSION_STORE_UNAVAILABLE',
                message: 'Unable to reach device session store.',
            };
        }
    },

    /**
     * Strictly validates an active session for a JWT containing a `sid` claim.
     * NEVER silently bypasses validation when the table is missing or unreachable: fails closed with 503.
     */
    async validateActiveSession({ sessionId, userId, touchLastActive = true }) {
        const cleanSid = String(sessionId || '').trim();
        const cleanUid = String(userId || '').trim();
        if (!cleanSid || !cleanUid) {
            return {
                valid: false,
                status: 401,
                code: 'SESSION_REVOKED',
                message: 'Invalid device session. Please sign in again.',
            };
        }

        try {
            const { data, error } = await supabaseAdmin
                .from(SESSION_TABLE)
                .select('id, user_id, user_role, device_id, device_name, device_type, platform, is_active, created_at, last_active_at, expires_at, revoked_at, revoked_reason')
                .eq('id', cleanSid)
                .maybeSingle();

            if (error) {
                return {
                    valid: false,
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Unable to verify device session right now. Please try again shortly.',
                };
            }

            if (!data || String(data.user_id || '').trim() !== cleanUid) {
                return {
                    valid: false,
                    status: 401,
                    code: 'SESSION_REVOKED',
                    message: 'This device session has been logged out or is no longer valid. Please sign in again.',
                };
            }

            if (data.is_active !== true || data.revoked_at) {
                return {
                    valid: false,
                    status: 401,
                    code: 'SESSION_REVOKED',
                    message: 'This device session was logged out. Please sign in again.',
                };
            }

            const expMs = data.expires_at ? new Date(data.expires_at).getTime() : 0;
            if (!expMs || Number.isNaN(expMs) || expMs <= Date.now()) {
                return {
                    valid: false,
                    status: 401,
                    code: 'SESSION_EXPIRED',
                    message: 'This device session has expired. Please sign in again.',
                };
            }

            // Throttled non-blocking last_active_at update (every 2 minutes)
            if (touchLastActive) {
                const lastMs = data.last_active_at ? new Date(data.last_active_at).getTime() : 0;
                if (!lastMs || (Date.now() - lastMs) >= LAST_ACTIVE_THROTTLE_MS) {
                    const nowIso = new Date().toISOString();
                    Promise.resolve(
                        supabaseAdmin
                            .from(SESSION_TABLE)
                            .update({ last_active_at: nowIso })
                            .eq('id', cleanSid)
                            .eq('user_id', cleanUid)
                            .eq('is_active', true)
                    ).catch(() => { });
                }
            }

            return { valid: true, session: data };
        } catch (_) {
            return {
                valid: false,
                status: 503,
                code: 'SESSION_STORE_UNAVAILABLE',
                message: 'Unable to verify device session right now. Please try again shortly.',
            };
        }
    },

    /**
     * Atomically rotates a device session's refresh token hash using PostgreSQL row-level
     * compare-and-swap (`WHERE id = sid AND user_id = uid AND is_active = true AND refresh_token_hash = oldHash`).
     *
     * If a previously rotated refresh token is replayed against an active session, revokes ONLY
     * that compromised device session (`TOKEN_REUSE`) without affecting other devices.
     */
    async rotateSessionRefreshToken({
        sessionId,
        userId,
        oldRefreshToken,
        newRefreshToken,
        ttlMs = DEFAULT_SESSION_TTL_MS,
    }) {
        const cleanSid = String(sessionId || '').trim();
        const cleanUid = String(userId || '').trim();
        if (!cleanSid || !cleanUid || !oldRefreshToken || !newRefreshToken) {
            return {
                ok: false,
                status: 401,
                code: 'SESSION_REVOKED',
                message: 'Invalid refresh session.',
            };
        }

        const oldHash = hashRefreshToken(oldRefreshToken);
        const newHash = hashRefreshToken(newRefreshToken);
        const nowIso = new Date().toISOString();
        const nextExpiresIso = new Date(Date.now() + ttlMs).toISOString();

        try {
            // Single atomic CAS UPDATE: only succeeds if session is active, unrevoked, unexpired, and matches oldHash
            const { data: updatedRows, error: updateErr } = await supabaseAdmin
                .from(SESSION_TABLE)
                .update({
                    refresh_token_hash: newHash,
                    last_active_at: nowIso,
                    expires_at: nextExpiresIso,
                })
                .eq('id', cleanSid)
                .eq('user_id', cleanUid)
                .eq('is_active', true)
                .is('revoked_at', null)
                .eq('refresh_token_hash', oldHash)
                .gt('expires_at', nowIso)
                .select('id, user_id, device_id, device_name, device_type, platform, app_version, ip_address, is_active, created_at, last_active_at, expires_at, revoked_at');

            if (updateErr) {
                return {
                    ok: false,
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Unable to verify refresh session right now. Please try again shortly.',
                };
            }

            if (Array.isArray(updatedRows) && updatedRows.length === 1) {
                return {
                    ok: true,
                    session: formatSafeDeviceSession(updatedRows[0], cleanSid),
                };
            }

            // CAS failed: inspect session to distinguish revoked/expired vs token reuse replay
            const { data: existing, error: readErr } = await supabaseAdmin
                .from(SESSION_TABLE)
                .select('id, user_id, is_active, revoked_at, expires_at, refresh_token_hash')
                .eq('id', cleanSid)
                .eq('user_id', cleanUid)
                .maybeSingle();

            if (readErr) {
                return {
                    ok: false,
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Unable to verify refresh session right now. Please try again shortly.',
                };
            }

            if (existing && existing.is_active === true && !existing.revoked_at && existing.refresh_token_hash !== oldHash) {
                // Detected replay of a rotated refresh token -> revoke ONLY this compromised device session
                await supabaseAdmin
                    .from(SESSION_TABLE)
                    .update({
                        is_active: false,
                        revoked_at: nowIso,
                        revoked_reason: 'TOKEN_REUSE',
                    })
                    .eq('id', cleanSid)
                    .eq('user_id', cleanUid)
                    .eq('is_active', true);

                return {
                    ok: false,
                    status: 401,
                    code: 'SESSION_REVOKED',
                    message: 'Refresh token reuse detected. This device has been signed out for security.',
                };
            }

            return {
                ok: false,
                status: 401,
                code: 'SESSION_REVOKED',
                message: 'This device session has been logged out or expired. Please sign in again.',
            };
        } catch (_) {
            return {
                ok: false,
                status: 503,
                code: 'SESSION_STORE_UNAVAILABLE',
                message: 'Unable to verify refresh session right now. Please try again shortly.',
            };
        }
    },

    /**
     * Lists ONLY active, non-expired device sessions belonging strictly to `userId`.
     */
    async listActiveSessionsForUser(userId, currentSessionId = null) {
        const cleanUid = String(userId || '').trim();
        if (!cleanUid) {
            return { ok: false, status: 401, code: 'UNAUTHORIZED', message: 'Authentication required.' };
        }
        const nowIso = new Date().toISOString();
        try {
            const { data, error } = await supabaseAdmin
                .from(SESSION_TABLE)
                .select('id, user_id, device_id, device_name, device_type, platform, app_version, ip_address, is_active, created_at, last_active_at, expires_at, revoked_at')
                .eq('user_id', cleanUid)
                .eq('is_active', true)
                .is('revoked_at', null)
                .gt('expires_at', nowIso)
                .order('last_active_at', { ascending: false });

            if (error) {
                return {
                    ok: false,
                    tableMissing: isTableUnavailableError(error),
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Active devices list is unavailable until database Migration 10 is applied.',
                };
            }

            const sessions = (Array.isArray(data) ? data : []).map((row) =>
                formatSafeDeviceSession(row, currentSessionId)
            );
            return { ok: true, sessions };
        } catch (_) {
            return {
                ok: false,
                status: 503,
                code: 'SESSION_STORE_UNAVAILABLE',
                message: 'Unable to load active devices right now.',
            };
        }
    },

    /**
     * Revokes a single device session ONLY if it belongs to `userId`.
     * Never affects any other active sessions of that user or any other user.
     */
    async revokeSession({ sessionId, userId, reason = 'REMOTE_REVOKE' }) {
        const cleanSid = String(sessionId || '').trim();
        const cleanUid = String(userId || '').trim();
        if (!cleanSid || !cleanUid) {
            return { ok: false, status: 400, code: 'INVALID_SESSION_ID', message: 'Session ID is required.' };
        }

        try {
            const { data: existing, error: readErr } = await supabaseAdmin
                .from(SESSION_TABLE)
                .select('id, user_id, fcm_token, is_active, revoked_at')
                .eq('id', cleanSid)
                .maybeSingle();

            if (readErr) {
                return {
                    ok: false,
                    tableMissing: isTableUnavailableError(readErr),
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Unable to revoke device session right now.',
                };
            }

            if (!existing) {
                return { ok: false, status: 404, code: 'SESSION_NOT_FOUND', message: 'Device session not found.' };
            }

            // Strict cross-doctor ownership enforcement
            if (String(existing.user_id || '').trim() !== cleanUid) {
                return {
                    ok: false,
                    status: 403,
                    code: 'FORBIDDEN_SESSION_ACCESS',
                    message: 'Access Denied: You can only manage your own active device sessions.',
                };
            }

            if (existing.is_active !== true || existing.revoked_at) {
                return {
                    ok: true,
                    alreadyRevoked: true,
                    sessionId: cleanSid,
                    revokedFcmToken: existing.fcm_token || null,
                };
            }

            const nowIso = new Date().toISOString();
            const { error: updErr } = await supabaseAdmin
                .from(SESSION_TABLE)
                .update({
                    is_active: false,
                    revoked_at: nowIso,
                    revoked_reason: reason,
                    fcm_token: null,
                })
                .eq('id', cleanSid)
                .eq('user_id', cleanUid);

            if (updErr) {
                return {
                    ok: false,
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Unable to revoke device session right now.',
                };
            }

            return {
                ok: true,
                alreadyRevoked: false,
                sessionId: cleanSid,
                revokedFcmToken: existing.fcm_token || null,
            };
        } catch (_) {
            return {
                ok: false,
                status: 503,
                code: 'SESSION_STORE_UNAVAILABLE',
                message: 'Unable to revoke device session right now.',
            };
        }
    },

    /**
     * Revokes all active device sessions for `userId` (optionally keeping `exceptSessionId`).
     */
    async revokeAllSessionsForUser({ userId, exceptSessionId = null, reason = 'LOGOUT_ALL' }) {
        const cleanUid = String(userId || '').trim();
        if (!cleanUid) {
            return { ok: false, status: 401, code: 'UNAUTHORIZED', message: 'Authentication required.' };
        }

        const nowIso = new Date().toISOString();
        try {
            let query = supabaseAdmin
                .from(SESSION_TABLE)
                .update({
                    is_active: false,
                    revoked_at: nowIso,
                    revoked_reason: reason,
                    fcm_token: null,
                })
                .eq('user_id', cleanUid)
                .eq('is_active', true);

            if (exceptSessionId && String(exceptSessionId).trim()) {
                query = query.neq('id', String(exceptSessionId).trim());
            }

            const { data, error } = await query.select('id');
            if (error) {
                return {
                    ok: false,
                    tableMissing: isTableUnavailableError(error),
                    status: 503,
                    code: 'SESSION_STORE_UNAVAILABLE',
                    message: 'Unable to log out devices right now.',
                };
            }

            return {
                ok: true,
                revokedCount: Array.isArray(data) ? data.length : 0,
            };
        } catch (_) {
            return {
                ok: false,
                status: 503,
                code: 'SESSION_STORE_UNAVAILABLE',
                message: 'Unable to log out devices right now.',
            };
        }
    },

    /**
     * Associates a per-device FCM push token with a specific active session row.
     */
    async updateSessionFcmToken({ sessionId, userId, fcmToken }) {
        const cleanSid = String(sessionId || '').trim();
        const cleanUid = String(userId || '').trim();
        const cleanFcm = typeof fcmToken === 'string' ? fcmToken.trim() : '';
        if (!cleanSid || !cleanUid || !cleanFcm || cleanFcm.startsWith('{')) {
            return { ok: false };
        }
        try {
            const sessTable = supabaseAdmin.from(SESSION_TABLE);
            if (sessTable && typeof sessTable.update === 'function') {
                await sessTable
                    .update({ fcm_token: null })
                    .eq('fcm_token', cleanFcm)
                    .neq('id', cleanSid);
            }
            const { error } = await supabaseAdmin
                .from(SESSION_TABLE)
                .update({ fcm_token: cleanFcm, last_active_at: new Date().toISOString() })
                .eq('id', cleanSid)
                .eq('user_id', cleanUid)
                .eq('is_active', true);
            return { ok: !error };
        } catch (_) {
            return { ok: false };
        }
    },
};

module.exports = deviceSessionService;


registerLazyModule("services/deviceSessionService", module.exports);
export default module.exports;
