const path = require('path');
const fs = require('fs');
const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const rateLimit = require('express-rate-limit');
const apiRoutes = require('./routes/api');

const app = express();

// Trust proxy for reverse proxy platforms like Render/Vercel
app.set('trust proxy', 1);

// ─────────────────────────────────────────────
// 1. CORS & PARSING MIDDLEWARE
// ─────────────────────────────────────────────
function isLoopbackOrigin(origin) {
    if (!origin) return false;
    return /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/i.test(String(origin).trim());
}

function isStagingEnvironment(env = process.env) {
    const nodeEnv = (env.NODE_ENV || 'development').trim().toLowerCase();
    const appEnv = (env.APP_ENV || '').trim().toLowerCase();
    const renderHost = (env.RENDER_EXTERNAL_HOSTNAME || env.RENDER_EXTERNAL_URL || '').trim().toLowerCase();
    const supabaseUrl = (env.SUPABASE_URL || '').trim().toLowerCase();
    return nodeEnv === 'staging' ||
        appEnv === 'staging' ||
        renderHost.includes('dentaguru-backend-test') ||
        supabaseUrl.includes('ojinzcdldwugpnxrnjcq');
}

function buildCorsOriginEvaluator(env = process.env) {
    const rawOrigins = (env.CORS_ORIGIN || env.WEB_APP_ORIGIN || '').trim();
    const allowlist = rawOrigins
        .split(',')
        .map(o => o.trim().replace(/\/+$/, ''))
        .filter(o => o.length > 0 && o !== '*');

    const nodeEnv = (env.NODE_ENV || 'development').trim().toLowerCase();
    const isStaging = isStagingEnvironment(env);
    const isProduction = nodeEnv === 'production' && !isStaging;

    // Never return wildcard '*' alongside credentials: true (invalid in browsers & insecure).
    if (allowlist.length === 0) {
        if (isProduction) {
            console.warn(`⚠️ [${nodeEnv}] CORS_ORIGIN is not set; browser cross-origin requests will be restricted to native mobile/non-origin clients.`);
            return (origin, callback) => {
                if (!origin) return callback(null, true);
                return callback(null, false);
            };
        }
        // Development & test with CORS_ORIGIN=* (or unset): allow localhost/127.0.0.1 and local dev origins cleanly.
        if (nodeEnv === 'development' && rawOrigins === '*') {
            return (origin, callback) => callback(null, true);
        }
        // Staging, development, and test: explicitly allow non-origin (mobile APK) and localhost/127.0.0.1 web dev origins (e.g. :5173, Chrome debug ports).
        return (origin, callback) => {
            if (!origin) return callback(null, true);
            const normalized = origin.trim().replace(/\/+$/, '');
            if (isLoopbackOrigin(normalized)) {
                return callback(null, true);
            }
            return callback(null, false);
        };
    }

    return (origin, callback) => {
        if (!origin) return callback(null, true);
        const normalized = origin.trim().replace(/\/+$/, '');
        if (allowlist.includes(normalized) || (!isProduction && isLoopbackOrigin(normalized))) {
            return callback(null, true);
        }
        return callback(null, false);
    };
}

const corsOptions = {
    origin: buildCorsOriginEvaluator(process.env),
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    allowedHeaders: [
        'Content-Type',
        'Authorization',
        'Accept',
        'Origin',
        'X-Requested-With',
        'Cache-Control',
        'Pragma',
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
        'X-App-Version'
    ],
    credentials: true,
    optionsSuccessStatus: 204,
    maxAge: 600
};
const crypto = require('crypto');
const { shouldLogHttpRequest } = require('./utils/logger');

// Safe structured request logger with correlation ID (runs before body parsers so even 400/413 carry X-Request-Id)
app.use((req, res, next) => {
    const startedAt = Date.now();
    req.id = req.headers['x-request-id']
        ? String(req.headers['x-request-id']).replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 64)
        : (typeof crypto.randomUUID === 'function' ? crypto.randomUUID() : `req_${Date.now()}`);
    res.setHeader('X-Request-Id', req.id);
    res.on('finish', () => {
        if (process.env.NODE_ENV === 'test') return;
        const durationMs = Date.now() - startedAt;
        const cleanPath = (req.originalUrl || req.url || '').split('?')[0];
        if (!shouldLogHttpRequest({ method: req.method, path: cleanPath, statusCode: res.statusCode })) {
            return;
        }
        const line = `[HTTP] [${req.id}] ${req.method} ${cleanPath} -> ${res.statusCode} (${durationMs}ms)`;
        if (res.statusCode >= 500) {
            console.error(line);
        } else if (res.statusCode >= 400) {
            console.warn(line);
        } else {
            console.log(line);
        }
    });
    next();
});

app.use(cors(corsOptions));
app.options('*', cors(corsOptions));
app.use(express.json({
    limit: '20mb',
    verify: (req, _res, buf) => {
        if (req.originalUrl && req.originalUrl.includes('/webhooks/whatsapp')) {
            req.rawBody = buf;
        }
    }
}));
app.use(express.urlencoded({ extended: true, limit: '20mb' }));

// ─────────────────────────────────────────────
// 2. SECURITY HEADERS — Helmet.js
// ─────────────────────────────────────────────
app.use(helmet({ crossOriginResourcePolicy: false }));

const SAFE_HOST_PATTERN = /^[a-zA-Z0-9.-]+(?::\d{1,5})?$/;
function escapeHtmlAttr(str) {
    return String(str || '')
        .replace(/&/g, '&amp;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;');
}

// Force HTTPS behind cloud reverse proxy in staging/production (validates Host header to prevent open redirects)
if (process.env.NODE_ENV === 'production' || process.env.NODE_ENV === 'staging') {
    app.use((req, res, next) => {
        if (req.headers['x-forwarded-proto'] && req.headers['x-forwarded-proto'] !== 'https') {
            const rawHost = String(req.headers.host || '').trim();
            const safeHost = SAFE_HOST_PATTERN.test(rawHost) ? rawHost : '';
            if (safeHost) {
                return res.redirect(301, `https://${safeHost}${req.url}`);
            }
        }
        next();
    });
}

// ─────────────────────────────────────────────
// 3. RATE LIMITING — Brute-force protection
// ─────────────────────────────────────────────

function isLoopbackIp(ip) {
    const raw = String(ip || '').trim().toLowerCase();
    return raw === '127.0.0.1' || raw === '::1' || raw === '::ffff:127.0.0.1' || raw === 'localhost';
}

function isAuthApiPath(req) {
    const cleanPath = String(req.originalUrl || req.url || '').split('?')[0].toLowerCase();
    return cleanPath === '/api/v1/auth'
        || cleanPath.startsWith('/api/v1/auth/')
        || cleanPath === '/api/auth'
        || cleanPath.startsWith('/api/auth/');
}

function buildRateLimitConfig(env = process.env) {
    const nodeEnv = (env.NODE_ENV || 'development').trim().toLowerCase();
    const isStaging = isStagingEnvironment(env);
    const isStrictProduction = nodeEnv === 'production' && !isStaging;
    const skipLoopback = nodeEnv === 'development' && !isStrictProduction;

    const parsedGeneralMax = Number.parseInt(String(env.API_RATE_LIMIT_MAX || ''), 10);
    const parsedAuthMax = Number.parseInt(String(env.AUTH_RATE_LIMIT_MAX || ''), 10);

    const generalMax = Number.isFinite(parsedGeneralMax) && parsedGeneralMax > 0
        ? parsedGeneralMax
        : (isStrictProduction ? 1500 : 5000);
    const authMax = Number.isFinite(parsedAuthMax) && parsedAuthMax > 0
        ? parsedAuthMax
        : (isStrictProduction ? 100 : 500);

    return {
        isStrictProduction,
        isStaging,
        skipLoopback,
        generalMax,
        authMax,
        windowMs: 15 * 60 * 1000,
    };
}

const rateLimitConfig = buildRateLimitConfig(process.env);

// General API rate limit (excludes /api/v1/auth/* so background reads/polling can never lock out sign-in/OTP)
const generalLimiter = rateLimit({
    windowMs: rateLimitConfig.windowMs,
    max: rateLimitConfig.generalMax,
    standardHeaders: true,
    legacyHeaders: false,
    skip: (req) => {
        if (isAuthApiPath(req)) return true;
        if (rateLimitConfig.skipLoopback && isLoopbackIp(req.ip)) return true;
        return false;
    },
    message: { success: false, message: 'Too many requests. Please try again later.' },
});

// Dedicated auth IP rate limit (OTP endpoints also enforce per-phone/email cooldown & hourly limits in otpStoreService)
const authLimiter = rateLimit({
    windowMs: rateLimitConfig.windowMs,
    max: rateLimitConfig.authMax,
    standardHeaders: true,
    legacyHeaders: false,
    skip: (req) => {
        if (rateLimitConfig.skipLoopback && isLoopbackIp(req.ip)) return true;
        return false;
    },
    message: { success: false, message: 'Too many authentication attempts. Please wait 15 minutes.' },
});

// Dedicated location proxy limiter (prevents paid Google Places/Geocoding quota abuse)
const locationLimiter = rateLimit({
    windowMs: rateLimitConfig.windowMs,
    max: rateLimitConfig.isStrictProduction ? 60 : 180,
    standardHeaders: true,
    legacyHeaders: false,
    skip: (req) => rateLimitConfig.skipLoopback && isLoopbackIp(req.ip),
    message: { success: false, message: 'Too many location lookup requests. Please wait a moment.' },
});

app.use('/api/v1/auth', authLimiter);
app.use('/api/v1/locations', locationLimiter);
app.use('/api/', generalLimiter);

// ─────────────────────────────────────────────
// 4. ROUTES
// ─────────────────────────────────────────────
const GS_HEALTH_LOGO_PATH = path.resolve(__dirname, '..', 'assets', 'gs-health-logo.png');

app.get('/assets/gs-health-logo.png', (req, res) => {
    if (!fs.existsSync(GS_HEALTH_LOGO_PATH)) {
        return res.status(404).json({ success: false, message: 'GS Health logo asset not found.' });
    }
    res.setHeader('Content-Type', 'image/png');
    res.setHeader('Cache-Control', 'public, max-age=86400');
    return res.sendFile(GS_HEALTH_LOGO_PATH);
});

// Open Graph landing page so WhatsApp rich link previews display the official GS Health logo
app.get('/gs-health', (req, res) => {
    const configuredOrigin = String(process.env.PUBLIC_APP_BASE_URL || process.env.RENDER_EXTERNAL_URL || '').trim().replace(/\/+$/, '');
    const rawProto = String(req.get('x-forwarded-proto') || req.protocol || 'https').split(',')[0].trim().toLowerCase();
    const reqProto = (rawProto === 'http' || rawProto === 'https') ? rawProto : 'https';
    const rawHost = String(req.get('host') || 'localhost:5000').trim();
    const reqHost = SAFE_HOST_PATTERN.test(rawHost) ? rawHost : 'localhost:5000';
    const baseOrigin = configuredOrigin || `${reqProto}://${reqHost}`;
    const logoUrl = escapeHtmlAttr(`${baseOrigin}/assets/gs-health-logo.png`);
    const html = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>GS Health — Smile • Care • Live Better</title>
  <meta name="description" content="GS Health — Verified doctors, clinics, appointments, and healthcare consultations." />
  <meta property="og:type" content="website" />
  <meta property="og:site_name" content="GS Health" />
  <meta property="og:title" content="GS Health — Smile • Care • Live Better" />
  <meta property="og:description" content="Verified doctors, clinics, appointments, and healthcare consultations." />
  <meta property="og:image" content="${logoUrl}" />
  <meta property="og:image:secure_url" content="${logoUrl}" />
  <meta property="og:image:type" content="image/png" />
  <meta property="og:image:alt" content="GS Health Logo" />
  <meta name="twitter:card" content="summary_large_image" />
  <meta name="twitter:title" content="GS Health — Smile • Care • Live Better" />
  <meta name="twitter:image" content="${logoUrl}" />
</head>
<body style="font-family:system-ui,-apple-system,sans-serif;display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0;background:#f8fafc;color:#012A58;">
  <div style="text-align:center;padding:32px;background:#fff;border-radius:20px;box-shadow:0 8px 24px rgba(1,42,88,0.08);max-width:360px;">
    <img src="${logoUrl}" alt="GS Health" style="max-width:200px;height:auto;margin-bottom:16px;" />
    <h1 style="margin:0 0 8px;font-size:22px;">GS HEALTH</h1>
    <p style="margin:0;color:#475569;font-size:14px;">Smile • Care • Live Better</p>
  </div>
</body>
</html>`;
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.setHeader('Cache-Control', 'public, max-age=3600');
    return res.status(200).send(html);
});

app.use('/api/v1', apiRoutes);

const { isPostgresConnected, isConnected } = require('./config/db');
const { checkSupabaseHealth } = require('./config/supabase');

const HEALTH_CACHE_TTL_MS = 60 * 1000; // 60s cache for healthy probes (cuts 24/7 Render /health DB queries by ~98%)
const HEALTH_UNHEALTHY_CACHE_TTL_MS = 10 * 1000; // 10s cache for unhealthy/timeout probes to detect recovery promptly without hammering DB
let _healthCacheEntry = null;
let _healthProbeInFlight = null;

async function getCachedSupabaseHealth({ forceRefresh = false } = {}) {
    const now = Date.now();
    if (!forceRefresh && _healthCacheEntry && now < _healthCacheEntry.expiresAt) {
        return { ..._healthCacheEntry.value, cached: true };
    }
    if (_healthProbeInFlight) {
        return _healthProbeInFlight;
    }
    _healthProbeInFlight = (async () => {
        try {
            const result = await checkSupabaseHealth();
            const ttl = result && result.status === 'connected'
                ? HEALTH_CACHE_TTL_MS
                : HEALTH_UNHEALTHY_CACHE_TTL_MS;
            _healthCacheEntry = {
                value: result,
                expiresAt: Date.now() + ttl,
            };
            return { ...result, cached: false };
        } finally {
            _healthProbeInFlight = null;
        }
    })();
    return _healthProbeInFlight;
}

// Health check endpoint with 60s cached Supabase PostgreSQL diagnostic status (returns HTTP 503 when unhealthy)
app.get('/health', async (req, res) => {
    const forceRefresh = String(req.query?.refresh || '').trim().toLowerCase() === 'true';
    const supabaseHealth = await getCachedSupabaseHealth({ forceRefresh });
    const dbHealthy = supabaseHealth.status === 'connected';
    const postgresStatus = (isPostgresConnected() || dbHealthy) ? 'connected' : 'disconnected';

    if (!dbHealthy) {
        return res.status(503).json({
            status: 'unhealthy',
            timestamp: new Date(),
            version: '2.0.0',
            services: {
                database: {
                    engine: 'PostgreSQL (Supabase)',
                    status: 'disconnected',
                },
                supabase: supabaseHealth
            }
        });
    }

    return res.status(200).json({
        status: 'healthy',
        timestamp: new Date(),
        version: '2.0.0',
        services: {
            database: {
                engine: 'PostgreSQL (Supabase)',
                status: postgresStatus,
            },
            supabase: supabaseHealth
        }
    });
});

// ─────────────────────────────────────────────
// 5. ERROR HANDLERS
// ─────────────────────────────────────────────
app.use((req, res, next) => {
    res.status(404).json({ success: false, message: 'Resource endpoint not found.' });
});

app.use((err, req, res, next) => {
    if (res.headersSent) {
        return next(err);
    }
    if (err && (err.type === 'entity.too.large' || err.status === 413 || (err.name === 'MulterError' && err.code === 'LIMIT_FILE_SIZE'))) {
        return res.status(413).json({
            success: false,
            code: 'PAYLOAD_TOO_LARGE',
            message: 'Uploaded file or payload is too large. Please keep files within the size limit.'
        });
    }
    if (err && err.name === 'MulterError') {
        return res.status(400).json({
            success: false,
            code: 'INVALID_UPLOAD',
            message: 'Invalid file upload request.'
        });
    }
    if (err && (err.type === 'entity.parse.failed' || (err instanceof SyntaxError && err.status === 400))) {
        return res.status(400).json({
            success: false,
            code: 'INVALID_JSON',
            message: 'Malformed JSON request body.'
        });
    }
    if (err && typeof err.statusCode === 'number' && err.statusCode >= 400 && err.statusCode < 500) {
        return res.status(err.statusCode).json({
            success: false,
            message: err.message || 'Bad request.'
        });
    }
    console.error(`[ERROR] [${req.id || 'no-id'}]`, err?.stack || err);
    res.status(500).json({ success: false, message: 'Internal server error occurred.' });
});

app.buildCorsOriginEvaluator = buildCorsOriginEvaluator;
app.isStagingEnvironment = isStagingEnvironment;
app.isLoopbackOrigin = isLoopbackOrigin;
app.isLoopbackIp = isLoopbackIp;
app.isAuthApiPath = isAuthApiPath;
app.buildRateLimitConfig = buildRateLimitConfig;
app.resetHealthCache = () => {
    _healthCacheEntry = null;
    _healthProbeInFlight = null;
};

module.exports = app;
