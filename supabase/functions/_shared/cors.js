// =============================================================================
// GS HEALTH — Edge Function CORS Policy (Mirrors backend/src/app.js exactly)
// =============================================================================
import { process } from './env.js';

export const ALLOWED_CORS_METHODS = 'GET, POST, PUT, PATCH, DELETE, OPTIONS';

export const ALLOWED_CORS_HEADERS = [
    'Content-Type',
    'Authorization',
    'Accept',
    'Origin',
    'X-Requested-With',
    'Cache-Control',
    'Pragma',
    'apikey',
    'x-client-info',
    'x-user-id',
    'X-User-Id',
    'x-staging-otp-key',
    'X-Staging-Otp-Key',
    'x-client-portal',
    'X-Client-Portal',
    'x-device-id',
    'X-Device-Id',
    'x-device-name',
    'X-Device-Name',
    'x-device-type',
    'X-Device-Type',
    'x-device-platform',
    'X-Device-Platform',
    'x-app-version',
    'X-App-Version',
];

export function isLoopbackOrigin(origin) {
    if (!origin) return false;
    return /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/i.test(String(origin).trim());
}

export function isStagingEnvironment(env = process.env) {
    const nodeEnv = (env.NODE_ENV || 'development').trim().toLowerCase();
    const appEnv = (env.APP_ENV || '').trim().toLowerCase();
    const supabaseUrl = (env.SUPABASE_URL || '').trim().toLowerCase();
    return (
        nodeEnv === 'staging' ||
        appEnv === 'staging' ||
        supabaseUrl.includes('ojinzcdldwugpnxrnjcq') ||
        supabaseUrl.includes('wskeaqayzyyuvuupeiis')
    );
}

export function isOriginAllowed(origin, env = process.env) {
    if (!origin) return true;
    const normalized = String(origin).trim().replace(/\/+$/, '');
    const rawOrigins = (env.CORS_ORIGIN || env.WEB_APP_ORIGIN || '').trim();
    const allowlist = rawOrigins
        .split(',')
        .map((o) => o.trim().replace(/\/+$/, ''))
        .filter((o) => o.length > 0 && o !== '*');

    const nodeEnv = (env.NODE_ENV || 'development').trim().toLowerCase();
    const isStaging = isStagingEnvironment(env);
    const isProduction = nodeEnv === 'production' && !isStaging;

    if (allowlist.length === 0) {
        if (isProduction) return false;
        if (nodeEnv === 'development' && rawOrigins === '*') return true;
        return isLoopbackOrigin(normalized);
    }

    return allowlist.includes(normalized) || (!isProduction && isLoopbackOrigin(normalized));
}

export function buildCorsHeaders(req, env = process.env) {
    const origin = req.headers.get('origin') || '';
    const headers = {
        'Vary': 'Origin',
        'Access-Control-Allow-Methods': ALLOWED_CORS_METHODS,
        'Access-Control-Allow-Headers': ALLOWED_CORS_HEADERS.join(', '),
        'Access-Control-Max-Age': '600',
        'X-Content-Type-Options': 'nosniff',
        'X-Frame-Options': 'DENY',
        'Referrer-Policy': 'no-referrer',
    };
    if (origin && isOriginAllowed(origin, env)) {
        headers['Access-Control-Allow-Origin'] = origin;
        headers['Access-Control-Allow-Credentials'] = 'true';
    }
    return headers;
}
