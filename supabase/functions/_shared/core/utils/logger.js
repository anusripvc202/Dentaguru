// Auto-ported from backend/src/utils/logger.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {

    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/logger`);
  }
}

/**
 * Environment-controlled logging utility (Phase D).
 *
 * Supported LOG_LEVEL values: 'silent' | 'error' | 'warn' | 'info' | 'debug'
 * Default:
 *   - 'error' when NODE_ENV === 'test'
 *   - 'warn'  when NODE_ENV === 'production'
 *   - 'info'  otherwise
 */

const LOG_LEVEL_WEIGHTS = {
    silent: -1,
    error: 0,
    warn: 1,
    info: 2,
    debug: 3,
};

function getLogLevel() {
    const explicit = String(process.env.LOG_LEVEL || '').trim().toLowerCase();
    if (Object.prototype.hasOwnProperty.call(LOG_LEVEL_WEIGHTS, explicit)) {
        return explicit;
    }
    const env = String(process.env.NODE_ENV || '').trim().toLowerCase();
    if (env === 'test') return 'error';
    if (env === 'production') return 'warn';
    return 'info';
}

function shouldLog(level) {
    const current = LOG_LEVEL_WEIGHTS[getLogLevel()];
    const target = LOG_LEVEL_WEIGHTS[String(level || 'info').trim().toLowerCase()];
    if (target === undefined) return false;
    return current >= target;
}

function isHealthCheckPath(cleanPath) {
    const p = String(cleanPath || '').trim().toLowerCase();
    return (
        p === '/health' ||
        p === '/gs-health' ||
        p === '/api/v1/health' ||
        p === '/api/v1/gs-health'
    );
}

function shouldLogHttpRequest({ method, path, statusCode }) {
    const m = String(method || '').toUpperCase();
    const code = Number(statusCode) || 200;

    // Always exclude CORS preflight OPTIONS noise
    if (m === 'OPTIONS') return false;

    // Always preserve server errors (5xx) and security/auth/rate-limit events (401, 403, 429)
    if (code >= 500) return shouldLog('error');
    if (code === 401 || code === 403 || code === 429) return shouldLog('warn');

    // Exclude successful/redirect health check probes from verbose access logs
    if (isHealthCheckPath(path) && code < 400) return false;

    // Other 4xx client errors log at warn; normal 2xx/3xx access logs require info/debug
    if (code >= 400) return shouldLog('warn');
    return shouldLog('info');
}

module.exports = {
    LOG_LEVEL_WEIGHTS,
    getLogLevel,
    shouldLog,
    isHealthCheckPath,
    shouldLogHttpRequest,
};



registerLazyModule("utils/logger", module.exports);
export default module.exports;
