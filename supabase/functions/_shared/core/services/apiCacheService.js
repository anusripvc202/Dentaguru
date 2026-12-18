// Auto-ported from backend/src/services/apiCacheService.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {

    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in services/apiCacheService`);
  }
}

/**
 * Scoped In-Memory TTL API Cache Service (Phase C).
 *
 * Designed strictly for read-heavy, relatively static reference & directory endpoints
 * (specialties, districts, clinic directories, doctor directories).
 *
 * Security & correctness invariants:
 * - Cache keys ALWAYS include full URL (path + sorted query params) AND caller
 *   authorization scope (role + userId for privileged/district-scoped callers).
 * - Never used for private medical records, appointments, referrals, or notifications.
 * - Automatic namespace invalidation on create/update/delete mutations.
 * - Bounded size (MAX_ENTRIES = 500) with FIFO eviction to prevent memory growth.
 * - Safe fallback: any cache error silently falls through to live DB handler.
 */

const MAX_ENTRIES = 500;

const CACHE_TTLS_MS = {
    specialties: 5 * 60 * 1000, // 300s (5 min)
    districts: 5 * 60 * 1000,   // 300s (5 min)
    clinics: 90 * 1000,         // 90s
    dentists: 90 * 1000,        // 90s
    admin_metrics: 45 * 1000,   // 45s (scoped per admin/coordinator userId)
};

const _store = new Map(); // fullKey -> { namespace, value, expiresAt }
const _inFlight = new Map(); // fullKey -> Promise (getOrSet)
const _middlewareInFlight = new Map(); // fullKey -> { promise, resolve } (cacheResponse)
const _stats = {
    hits: 0,
    misses: 0,
    coalesced: 0,
    invalidations: 0,
};

function buildAuthScope(req) {
    if (!req || !req.user) return 'anon';
    const role = String(req.user.role || '').trim().toLowerCase();
    const id = String(req.user.id || '').trim();
    if (!role) return 'anon';
    // Strictly isolate authenticated Patients from anonymous callers AND from other Patients,
    // and isolate Doctor, Clinic, Admin, Coordinator, and Sub-Admin by exact role + userId.
    return id ? `${role}:${id}` : role;
}

function buildCacheKey(namespace, req) {
    const scope = buildAuthScope(req);
    const basePath = (req.baseUrl || '') + (req.path || '');
    const entries = Object.entries(req.query || {})
        .filter(([k]) => k !== 'refresh' && k !== '_')
        .sort(([a], [b]) => a.localeCompare(b))
        .map(([k, v]) => `${k}=${String(v)}`);
    return `${namespace}|${scope}|${basePath}?${entries.join('&')}`;
}

function _evictIfNeeded() {
    while (_store.size >= MAX_ENTRIES) {
        const oldestKey = _store.keys().next().value;
        if (oldestKey === undefined) break;
        _store.delete(oldestKey);
    }
}

function getCachedValue(fullKey) {
    const entry = _store.get(fullKey);
    if (!entry) return null;
    if (Date.now() >= entry.expiresAt) {
        _store.delete(fullKey);
        return null;
    }
    _stats.hits += 1;
    return entry.value;
}

function setCachedValue(namespace, fullKey, value, ttlMs) {
    if (!ttlMs || ttlMs <= 0) return;
    _evictIfNeeded();
    _store.set(fullKey, {
        namespace,
        value,
        expiresAt: Date.now() + ttlMs,
    });
}

function invalidateNamespace(namespace) {
    if (!namespace) return 0;
    let removed = 0;
    for (const [k, entry] of _store.entries()) {
        if (entry.namespace === namespace) {
            _store.delete(k);
            removed += 1;
        }
    }
    _stats.invalidations += 1;
    return removed;
}

function invalidateNamespaces(namespaces = []) {
    let total = 0;
    for (const ns of namespaces) {
        total += invalidateNamespace(ns);
    }
    return total;
}

/**
 * Reusable async get-or-set helper with concurrent miss coalescing.
 */
async function getOrSet(namespace, key, ttlMs, fetcher) {
    const fullKey = `${namespace}|${key}`;
    try {
        const hit = getCachedValue(fullKey);
        if (hit !== null) return hit;

        if (_inFlight.has(fullKey)) {
            _stats.coalesced += 1;
            return await _inFlight.get(fullKey);
        }

        _stats.misses += 1;
        const promise = Promise.resolve()
            .then(() => fetcher())
            .then((val) => {
                setCachedValue(namespace, fullKey, val, ttlMs);
                return val;
            })
            .finally(() => {
                _inFlight.delete(fullKey);
            });
        _inFlight.set(fullKey, promise);
        return await promise;
    } catch (_) {
        return await fetcher();
    }
}

/**
 * Express GET middleware for safe, authorization-scoped TTL caching with
 * concurrent cache-miss coalescing (M-3).
 * Bypasses cache when `?refresh=true` is passed.
 */
function cacheResponse(namespace, ttlMs) {
    const effectiveTtl = ttlMs || CACHE_TTLS_MS[namespace] || 60 * 1000;
    return async (req, res, next) => {
        if (req.method !== 'GET') return next();
        const forceRefresh = String(req.query?.refresh || '').trim().toLowerCase() === 'true';
        const fullKey = buildCacheKey(namespace, req);

        if (!forceRefresh) {
            try {
                const cached = getCachedValue(fullKey);
                if (cached !== null) {
                    res.setHeader('X-Cache', 'HIT');
                    res.setHeader('X-Cache-Namespace', namespace);
                    return res.status(200).json(cached);
                }

                // Coalesce simultaneous identical cache misses for the exact same scoped key
                if (_middlewareInFlight.has(fullKey)) {
                    _stats.coalesced += 1;
                    const shared = await _middlewareInFlight.get(fullKey).promise;
                    if (shared && shared.ok && !res.headersSent) {
                        res.setHeader('X-Cache', 'COALESCED');
                        res.setHeader('X-Cache-Namespace', namespace);
                        return res.status(shared.statusCode || 200).json(shared.body);
                    }
                    // If leader failed/errored, fall through so this request can execute/retry cleanly
                }
            } catch (_) {
                // Safe fallback to live handler
            }
        }

        _stats.misses += 1;
        res.setHeader('X-Cache', 'MISS');
        res.setHeader('X-Cache-Namespace', namespace);

        let resolveFlight = null;
        let settled = false;
        const settleFlight = (payload) => {
            if (settled) return;
            settled = true;
            _middlewareInFlight.delete(fullKey);
            if (resolveFlight) resolveFlight(payload);
        };

        if (!forceRefresh) {
            const promise = new Promise((resolve) => {
                resolveFlight = resolve;
            });
            _middlewareInFlight.set(fullKey, { promise, resolve: resolveFlight });
        }

        const originalJson = res.json.bind(res);
        res.json = (body) => {
            try {
                if (res.statusCode === 200 && body && body.success !== false) {
                    setCachedValue(namespace, fullKey, body, effectiveTtl);
                    settleFlight({ ok: true, statusCode: 200, body });
                } else {
                    settleFlight({ ok: false });
                }
            } catch (_) {
                settleFlight({ ok: false });
            }
            return originalJson(body);
        };

        res.on('finish', () => settleFlight({ ok: false }));
        res.on('close', () => settleFlight({ ok: false }));

        return next();
    };
}

/**
 * Express mutation middleware that invalidates target cache namespaces
 * immediately after a successful 2xx response.
 */
function invalidateOnSuccess(namespaces = []) {
    const list = Array.isArray(namespaces) ? namespaces : [namespaces];
    return (req, res, next) => {
        res.on('finish', () => {
            if (res.statusCode >= 200 && res.statusCode < 300) {
                invalidateNamespaces(list);
            }
        });
        return next();
    };
}

function getCacheStats() {
    const totalLookups = _stats.hits + _stats.misses;
    return {
        ..._stats,
        size: _store.size,
        hitRate: totalLookups > 0 ? Number(((_stats.hits / totalLookups) * 100).toFixed(1)) : 0,
    };
}

function clearAllCache() {
    _store.clear();
    _inFlight.clear();
    _middlewareInFlight.clear();
    _stats.hits = 0;
    _stats.misses = 0;
    _stats.coalesced = 0;
    _stats.invalidations = 0;
}

module.exports = {
    CACHE_TTLS_MS,
    buildAuthScope,
    buildCacheKey,
    getOrSet,
    cacheResponse,
    invalidateOnSuccess,
    invalidateNamespace,
    invalidateNamespaces,
    getCacheStats,
    clearAllCache,
};


registerLazyModule("services/apiCacheService", module.exports);
export default module.exports;
