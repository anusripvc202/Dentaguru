// =============================================================================
// GS HEALTH — Edge-Native Secrets Resolver
// Supports GS_REALTIME_JWT_SECRET (since Supabase CLI reserves SUPABASE_* prefix)
// alongside SUPABASE_JWT_SECRET and all existing fail-closed checks.
// =============================================================================
import crypto from 'node:crypto';
import { Buffer } from 'node:buffer';
import { process } from '../env.js';

export const WEAK_DEFAULT_SECRETS = new Set([
    'supersecretjwtkey123',
    'supersecretrefreshkey456',
    'gs_health_otp_salt_2026',
    'dentaguru_super_secret_jwt_key_2026',
    'dentaguru_super_secret_refresh_key_2026',
    'fallback_secret',
    'changeme',
    'secret',
]);

const ephemeralDevSecrets = new Map();

export function getNodeEnv(env = process.env) {
    return (env.NODE_ENV || env.APP_ENV || 'development').trim().toLowerCase();
}

export function isCloudEnv(env = process.env) {
    const nodeEnv = getNodeEnv(env);
    if (nodeEnv === 'test') return false;
    if (nodeEnv === 'production' || nodeEnv === 'staging') return true;
    const supabaseUrl = String(env.SUPABASE_URL || '').trim().toLowerCase();
    return typeof Deno !== 'undefined' || (supabaseUrl.startsWith('https://') && supabaseUrl.includes('.supabase.co'));
}

export function isStrictProductionEnv(env = process.env) {
    return getNodeEnv(env) === 'production';
}

export function isStagingOnScreenOtpEnv(env = process.env) {
    if (getNodeEnv(env) !== 'staging') return false;
    return (env.OTP_DELIVERY_MODE || '').trim().toLowerCase() === 'on_screen';
}

function isPlaceholderOrWeakSecret(raw) {
    if (!raw) return true;
    const lower = raw.toLowerCase();
    return (
        lower.includes('placeholder') ||
        lower.startsWith('your-') ||
        lower.startsWith('replace-with-') ||
        WEAK_DEFAULT_SECRETS.has(raw)
    );
}

function resolveSecret(envKey, env = process.env) {
    const raw = (env[envKey] || '').toString().trim();
    const isWeak = isPlaceholderOrWeakSecret(raw);

    if (isCloudEnv(env)) {
        if (isWeak || raw.length < 16) {
            throw new Error(
                `GS HEALTH Security Configuration Error (${getNodeEnv(env)}): Missing or weak ${envKey}. Set a strong secret (>=16 chars) via supabase secrets set.`
            );
        }
        return raw;
    }

    if (raw && !isWeak) return raw;
    if (!ephemeralDevSecrets.has(envKey)) {
        ephemeralDevSecrets.set(envKey, crypto.randomBytes(32).toString('hex'));
    }
    return ephemeralDevSecrets.get(envKey);
}

export function getJwtSecret(env = process.env) {
    return resolveSecret('JWT_SECRET', env);
}

export function getRefreshSecret(env = process.env) {
    return resolveSecret('REFRESH_SECRET', env);
}

export function getOtpSalt(env = process.env) {
    return resolveSecret('OTP_SALT', env);
}

function resolveRawSupabaseJwtSecret(env = process.env) {
    const custom = (env.GS_REALTIME_JWT_SECRET || '').toString().trim();
    if (custom) return custom;
    return (env.SUPABASE_JWT_SECRET || '').toString().trim();
}

export function hasSupabaseJwtSecret(env = process.env) {
    const raw = resolveRawSupabaseJwtSecret(env);
    return Boolean(raw && raw.length >= 16 && !isPlaceholderOrWeakSecret(raw));
}

export function getSupabaseJwtSecret(env = process.env) {
    const raw = resolveRawSupabaseJwtSecret(env);
    if (!raw || raw.length < 16 || isPlaceholderOrWeakSecret(raw)) {
        throw new Error(
            `GS HEALTH Security Configuration Error (${getNodeEnv(env)}): Missing or weak GS_REALTIME_JWT_SECRET / SUPABASE_JWT_SECRET.`
        );
    }
    return raw;
}

export function getStagingOtpAccessKey(env = process.env) {
    const raw = (env.STAGING_OTP_ACCESS_KEY || '').toString().trim();
    if (isStagingOnScreenOtpEnv(env)) {
        if (!raw || raw.length < 16 || isPlaceholderOrWeakSecret(raw)) {
            throw new Error(
                'GS HEALTH Security Configuration Error (staging): Missing or weak STAGING_OTP_ACCESS_KEY while OTP_DELIVERY_MODE=on_screen.'
            );
        }
        return raw;
    }
    if (raw && !isPlaceholderOrWeakSecret(raw)) return raw;
    return '';
}

const STAGING_LOOPBACK_ORIGIN_REGEX = /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/i;

function timingSafeStringEqual(a, b) {
    if (!a || !b) return false;
    const hashA = crypto.createHash('sha256').update(String(a)).digest();
    const hashB = crypto.createHash('sha256').update(String(b)).digest();
    return crypto.timingSafeEqual(hashA, hashB);
}

function extractHeaderCaseInsensitive(req, headerName) {
    if (!req) return '';
    if (typeof req.get === 'function') {
        const direct = req.get(headerName);
        if (direct) return String(direct).trim();
    }
    const headers = req.headers || {};
    const targetLower = headerName.toLowerCase();
    for (const [key, val] of Object.entries(headers)) {
        if (key.toLowerCase() === targetLower && val !== undefined && val !== null) {
            return String(Array.isArray(val) ? val[0] : val).trim();
        }
    }
    return '';
}

export function isAuthorizedStagingAdminWebOrigin(req, env = process.env) {
    if (isStrictProductionEnv(env)) return false;
    const deliveryMode = (env.OTP_DELIVERY_MODE || '').trim().toLowerCase();
    if (deliveryMode !== 'on_screen') return false;

    if (isStagingOnScreenOtpEnv(env)) {
        try {
            if (!getStagingOtpAccessKey(env)) return false;
        } catch (_) {
            return false;
        }
    }

    const rawOrigin = extractHeaderCaseInsensitive(req, 'origin').replace(/\/+$/, '');
    if (!rawOrigin) return false;
    if (STAGING_LOOPBACK_ORIGIN_REGEX.test(rawOrigin)) return true;

    const allowedOrigins = String(env.CORS_ORIGIN || env.WEB_APP_ORIGIN || '')
        .split(',')
        .map((o) => o.trim().replace(/\/+$/, '').toLowerCase())
        .filter((o) => o.length > 0 && o !== '*');
    return allowedOrigins.includes(rawOrigin.toLowerCase());
}

export function isAuthorizedStagingOtpRequest(req, env = process.env) {
    if (isStrictProductionEnv(env)) {
        return { authorized: false, required: false };
    }

    let configuredKey = '';
    try {
        configuredKey = getStagingOtpAccessKey(env);
    } catch (_) {
        return { authorized: false, required: true, reason: 'MISCONFIGURED' };
    }

    if (isStagingOnScreenOtpEnv(env)) {
        if (!configuredKey) {
            return { authorized: false, required: true, reason: 'MISCONFIGURED' };
        }
        const providedKey = extractHeaderCaseInsensitive(req, 'x-staging-otp-key');
        if (providedKey && timingSafeStringEqual(providedKey, configuredKey)) {
            return { authorized: true, required: true };
        }
        const clientPortal = (
            extractHeaderCaseInsensitive(req, 'x-client-portal') ||
            String(req?.body?.portal || req?.body?.clientPortal || '')
        ).trim().toLowerCase();
        if (clientPortal === 'admin_web' && isAuthorizedStagingAdminWebOrigin(req, env)) {
            return { authorized: true, required: true };
        }
        return { authorized: false, required: true };
    }

    if (configuredKey) {
        const providedKey = extractHeaderCaseInsensitive(req, 'x-staging-otp-key');
        if (providedKey && timingSafeStringEqual(providedKey, configuredKey)) {
            return { authorized: true, required: true };
        }
        return { authorized: false, required: true };
    }

    return { authorized: true, required: false };
}

export function validateCloudSecuritySecrets(env = process.env) {
    if (!isCloudEnv(env)) return true;
    getJwtSecret(env);
    getRefreshSecret(env);
    getOtpSalt(env);
    if (isStagingOnScreenOtpEnv(env)) {
        getStagingOtpAccessKey(env);
    }
    return true;
}

export default {
    WEAK_DEFAULT_SECRETS,
    getNodeEnv,
    isCloudEnv,
    isStrictProductionEnv,
    isStagingOnScreenOtpEnv,
    getJwtSecret,
    getRefreshSecret,
    getOtpSalt,
    hasSupabaseJwtSecret,
    getSupabaseJwtSecret,
    getStagingOtpAccessKey,
    isAuthorizedStagingAdminWebOrigin,
    isAuthorizedStagingOtpRequest,
    validateCloudSecuritySecrets,
};
