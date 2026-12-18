// =============================================================================
// GS HEALTH — Edge-Native Supabase Client Factory
// Auto-reads SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY
// provided by Supabase Edge Runtime (Project: wskeaqayzyyuvuupeiis).
// =============================================================================
import { createClient } from 'npm:@supabase/supabase-js@2.49.1';
import { process, syncRuntimeEnv } from '../env.js';

syncRuntimeEnv();

export const PRODUCTION_SUPABASE_PROJECT_REF = 'fommrwxpqzkcktweosgp';
export const TARGET_EDGE_SUPABASE_PROJECT_REF = 'wskeaqayzyyuvuupeiis';

export function resolveSupabaseConfig(env = process.env) {
    const nodeEnv = (env.NODE_ENV || 'development').trim().toLowerCase();
    const isProduction = nodeEnv === 'production';

    const supabaseUrl = (env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
    const supabaseAnonKey = (env.SUPABASE_ANON_KEY || '').trim();
    const supabaseServiceKey = (env.SUPABASE_SERVICE_ROLE_KEY || '').trim();

    const missing = [];
    if (!supabaseUrl || supabaseUrl.toLowerCase().includes('placeholder')) missing.push('SUPABASE_URL');
    if (!supabaseAnonKey || supabaseAnonKey.toLowerCase().includes('placeholder')) missing.push('SUPABASE_ANON_KEY');
    if (!supabaseServiceKey || supabaseServiceKey.toLowerCase().includes('placeholder')) missing.push('SUPABASE_SERVICE_ROLE_KEY');

    if (missing.length > 0) {
        throw new Error(
            `GS HEALTH Supabase Edge Configuration Error (${nodeEnv}): Missing required environment variable(s): ${missing.join(', ')}.`
        );
    }

    if (!/^https?:\/\//i.test(supabaseUrl)) {
        throw new Error(`GS HEALTH Supabase Configuration Error (${nodeEnv}): SUPABASE_URL must be a valid HTTP(S) URL.`);
    }

    if (!isProduction) {
        const normalizedUrl = supabaseUrl.toLowerCase();
        const prodUrl = (env.PRODUCTION_SUPABASE_URL || '').trim().toLowerCase().replace(/\/+$/, '');
        if (
            normalizedUrl.includes(PRODUCTION_SUPABASE_PROJECT_REF) ||
            (prodUrl && normalizedUrl === prodUrl)
        ) {
            throw new Error(
                `GS HEALTH Isolation Error (${nodeEnv}): Non-production Edge Function must never connect to production Supabase (${PRODUCTION_SUPABASE_PROJECT_REF}).`
            );
        }
    }

    return { supabaseUrl, supabaseAnonKey, supabaseServiceKey };
}

let _supabaseClient = null;
let _supabaseAdminClient = null;

function ensureClients() {
    if (_supabaseClient && _supabaseAdminClient) {
        return { supabase: _supabaseClient, supabaseAdmin: _supabaseAdminClient };
    }
    const { supabaseUrl, supabaseAnonKey, supabaseServiceKey } = resolveSupabaseConfig(process.env);
    _supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
        auth: { autoRefreshToken: false, persistSession: false },
    });
    _supabaseAdminClient = createClient(supabaseUrl, supabaseServiceKey, {
        auth: { autoRefreshToken: false, persistSession: false },
    });
    return { supabase: _supabaseClient, supabaseAdmin: _supabaseAdminClient };
}

// Lazy proxies so importing the module in tests without env vars doesn't crash until used
export const supabase = new Proxy({}, {
    get(_t, prop) {
        const client = ensureClients().supabase;
        const val = client[prop];
        return typeof val === 'function' ? val.bind(client) : val;
    },
});

export const supabaseAdmin = new Proxy({}, {
    get(_t, prop) {
        const client = ensureClients().supabaseAdmin;
        const val = client[prop];
        return typeof val === 'function' ? val.bind(client) : val;
    },
});

/**
 * Creates a user-scoped Supabase client forwarding the caller's Authorization JWT
 * for RLS-enforced database reads when needed.
 */
export function createUserScopedClient(authHeader) {
    const { supabaseUrl, supabaseAnonKey } = resolveSupabaseConfig(process.env);
    return createClient(supabaseUrl, supabaseAnonKey, {
        auth: { autoRefreshToken: false, persistSession: false },
        global: {
            headers: authHeader ? { Authorization: authHeader } : {},
        },
    });
}

export async function initializeStorageBucket() {
    // Declaratively provisioned in supabase/migrations/20261202000001_edge_functions_storage_rls_and_missing_tables.sql
    return { initialized: true, bucket: 'dentaguru-storage' };
}

export async function checkSupabaseHealth() {
    const start = Date.now();
    try {
        const timeoutPromise = new Promise((_, reject) =>
            setTimeout(() => reject(new Error('Supabase health probe timed out after 8000ms')), 8000)
        );
        const queryPromise = supabaseAdmin
            .from('users')
            .select('id', { count: 'exact', head: true });
        const { error } = await Promise.race([queryPromise, timeoutPromise]);
        if (error) {
            return { status: 'error', message: error.message, latencyMs: Date.now() - start };
        }
        return { status: 'connected', latencyMs: Date.now() - start };
    } catch (err) {
        return { status: 'error', message: err?.message || 'Supabase health check failed', latencyMs: Date.now() - start };
    }
}

export default {
    supabase,
    supabaseAdmin,
    createUserScopedClient,
    initializeStorageBucket,
    checkSupabaseHealth,
    resolveSupabaseConfig,
    PRODUCTION_SUPABASE_PROJECT_REF,
    TARGET_EDGE_SUPABASE_PROJECT_REF,
};
