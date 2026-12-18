// =============================================================================
// GS HEALTH — Supabase Edge Functions Runtime Environment & Background Helper
// Compatible with both Supabase Edge Runtime (Deno) and Node.js ESM tests.
// =============================================================================
import process from 'node:process';

/**
 * Syncs Deno.env into node:process env once at isolate boot so ported modules
 * reading `process.env.*` seamlessly pick up `supabase secrets`.
 */
export function syncRuntimeEnv() {
    const denoEnv = globalThis?.Deno?.env;
    if (denoEnv && typeof denoEnv.toObject === 'function') {
        try {
            const all = denoEnv.toObject();
            for (const [k, v] of Object.entries(all)) {
                if (v !== undefined && process.env[k] === undefined) {
                    process.env[k] = v;
                }
            }
        } catch (_) {
            // Ignore if --allow-env restricts enumeration
        }
    }
    return process.env;
}

export function getEnv(key, fallback = '') {
    const denoEnv = globalThis?.Deno?.env;
    if (denoEnv && typeof denoEnv.get === 'function') {
        try {
            const v = denoEnv.get(key);
            if (v !== undefined && v !== null) return v;
        } catch (_) { }
    }
    const pv = process.env[key];
    return pv !== undefined && pv !== null ? pv : fallback;
}

/**
 * Keeps async side-effects (FCM push dispatch, session touch, audit writes)
 * alive after an Edge Function returns its HTTP Response.
 */
export function runInBackground(promise) {
    const wrapped = Promise.resolve(promise).catch(() => { });
    const edgeRuntime = globalThis?.EdgeRuntime;
    if (edgeRuntime && typeof edgeRuntime.waitUntil === 'function') {
        try {
            edgeRuntime.waitUntil(wrapped);
            return wrapped;
        } catch (_) { }
    }
    return wrapped;
}

syncRuntimeEnv();
export { process };
