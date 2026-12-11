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
app.use(cors(corsOptions));
app.options('*', cors(corsOptions));
app.use(express.json({ limit: '20mb' }));
app.use(express.urlencoded({ extended: true, limit: '20mb' }));

// Safe structured request logger (never logs bodies, OTP codes, passwords, or auth tokens)
app.use((req, res, next) => {
    const startedAt = Date.now();
    res.on('finish', () => {
        if (process.env.NODE_ENV === 'test') return;
        const durationMs = Date.now() - startedAt;
        const cleanPath = (req.originalUrl || req.url || '').split('?')[0];
        console.log(`[HTTP] ${req.method} ${cleanPath} -> ${res.statusCode} (${durationMs}ms)`);
    });
    next();
});

// ─────────────────────────────────────────────
// 2. SECURITY HEADERS — Helmet.js
// ─────────────────────────────────────────────
app.use(helmet({ crossOriginResourcePolicy: false }));

// Force HTTPS behind cloud reverse proxy in staging/production
if (process.env.NODE_ENV === 'production' || process.env.NODE_ENV === 'staging') {
    app.use((req, res, next) => {
        if (req.headers['x-forwarded-proto'] && req.headers['x-forwarded-proto'] !== 'https') {
            return res.redirect(301, `https://${req.headers.host}${req.url}`);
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

app.use('/api/v1/auth', authLimiter);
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
    const reqProto = req.get('x-forwarded-proto') || req.protocol || 'https';
    const reqHost = req.get('host') || 'localhost:5000';
    const baseOrigin = configuredOrigin || `${reqProto}://${reqHost}`;
    const logoUrl = `${baseOrigin}/assets/gs-health-logo.png`;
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

// Health check endpoint with live Supabase PostgreSQL diagnostic status (returns HTTP 503 when unhealthy)
app.get('/health', async (req, res) => {
    const supabaseHealth = await checkSupabaseHealth();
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
    if (err && (err.type === 'entity.too.large' || err.status === 413)) {
        return res.status(413).json({
            success: false,
            code: 'PAYLOAD_TOO_LARGE',
            message: 'Uploaded file is too large. Please keep files under 10 MB.'
        });
    }
    console.error(err.stack);
    res.status(500).json({ success: false, message: 'Internal server error occurred.' });
});

app.buildCorsOriginEvaluator = buildCorsOriginEvaluator;
app.isStagingEnvironment = isStagingEnvironment;
app.isLoopbackOrigin = isLoopbackOrigin;
app.isLoopbackIp = isLoopbackIp;
app.isAuthApiPath = isAuthApiPath;
app.buildRateLimitConfig = buildRateLimitConfig;

module.exports = app;
