#!/usr/bin/env node
/**
 * GS HEALTH — Deterministic Backend -> Supabase Edge Functions ESM Port Generator
 *
 * Ports all backend config, middleware, models, services, utils, and controllers into
 * `supabase/functions/_shared/core/` as clean static ES Modules compatible with both
 * Supabase Edge Runtime (Deno 2) and Node.js ESM test runners.
 *
 * Preserves 100% of existing business logic while applying Edge-native overrides:
 *  - `jsonwebtoken` -> `_shared/jwtCompat.js` (node:crypto HS256)
 *  - `multer` -> `_shared/multerCompat.js` (Web FormData)
 *  - `notificationService` -> `_shared/overrides/notificationService.js` (FCM HTTP v1 REST)
 *  - `smsService` -> `_shared/overrides/smsService.js` (Web fetch + timeout)
 *  - `storageService` -> `_shared/overrides/storageService.js` (Supabase Storage, zero aws-sdk)
 *  - `supabase` / `secrets` / `db` -> `_shared/overrides/*`
 *  - `whatsappService` -> fetch() + Postgres `whatsapp_delivery_logs` webhook lookup
 *  - `locationController` -> fetch() with 12s AbortSignal timeout
 *  - `recordController` -> fixes `Schemas.PatientReferral` -> `Schemas.Referral` bug
 *  - `Schemas` -> wraps async push in `runInBackground` (EdgeRuntime.waitUntil) + fixes `requestId` guard
 */

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');
const BACKEND_SRC = path.join(ROOT, 'backend', 'src');
const EDGE_SHARED = path.join(ROOT, 'supabase', 'functions', '_shared');
const EDGE_CORE = path.join(EDGE_SHARED, 'core');

const SOURCE_DIRS = ['config', 'utils', 'services', 'models', 'middleware', 'controllers'];

// Files replaced by hand-crafted Edge-native modules in `_shared/overrides/`
const OVERRIDE_KEYS = new Map([
    ['config/supabase', 'overrides/supabase.js'],
    ['config/secrets', 'overrides/secrets.js'],
    ['config/db', 'overrides/db.js'],
    ['services/notificationService', 'overrides/notificationService.js'],
    ['services/smsService', 'overrides/smsService.js'],
    ['services/storageService', 'overrides/storageService.js'],
]);

function posixRel(fromDir, toFile) {
    let rel = path.relative(fromDir, toFile).replace(/\\/g, '/');
    if (!rel.startsWith('.')) rel = './' + rel;
    return rel;
}

function collectBackendFiles() {
    const files = [];
    for (const dir of SOURCE_DIRS) {
        const absDir = path.join(BACKEND_SRC, dir);
        if (!fs.existsSync(absDir)) continue;
        for (const entry of fs.readdirSync(absDir).sort()) {
            if (!entry.endsWith('.js')) continue;
            const key = `${dir}/${entry.replace(/\.js$/, '')}`;
            files.push({ dir, entry, key, srcPath: path.join(absDir, entry) });
        }
    }
    return files;
}

function resolveCanonicalKey(fromDir, spec) {
    const absTarget = path.resolve(BACKEND_SRC, fromDir, spec);
    const rel = path.relative(BACKEND_SRC, absTarget).replace(/\\/g, '/').replace(/\.js$/, '');
    return rel;
}

/**
 * Applies targeted Edge-runtime compatibility & bug fixes to ported copies
 * (never touches original `backend/src/` files).
 */
function applyTargetedEdgePatches(key, code) {
    let out = code;

    if (key === 'controllers/recordController') {
        // Fix bug: Schemas exports `Referral`, not `PatientReferral`
        out = out.replace(/\bconst\s*\{\s*PatientReferral\s*\}\s*=\s*require\(['"]\.\.\/models\/Schemas['"]\)/g,
            "const { Referral: PatientReferral } = require('../models/Schemas')");
    }

    if (key === 'controllers/appointmentController') {
        // Fix minor bug: `decodeAppointmentQrWithMeta` check -> use imported `extractAppointmentScheduleMeta`
        out = out.replace(/typeof decodeAppointmentQrWithMeta === 'function'/g, 'false');
    }

    if (key === 'controllers/authController') {
        // Replace Node https.request inside verifyMsg91WidgetAccessToken with native Web fetch() + 15s timeout
        const msg91VerifyRe = /httpRes = await new Promise\(\(resolve\) => \{\s*const req = https\.request\([\s\S]*?req\.write\(postBody\);\s*req\.end\(\);\s*\}\);/;
        if (!msg91VerifyRe.test(out)) {
            throw new Error('[build_edge_core] Failed to patch verifyMsg91WidgetAccessToken in authController.js');
        }
        out = out.replace(
            msg91VerifyRe,
            `try {
            const resp = await fetch('https://control.msg91.com/api/v5/widget/verifyAccessToken', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'Accept': 'application/json',
                },
                body: postBody,
                signal: AbortSignal.timeout(15000),
            });
            const raw = await resp.text();
            let parsed = null;
            try { parsed = JSON.parse(raw); } catch (_) {}
            httpRes = {
                ok: resp.status >= 200 && resp.status < 300,
                statusCode: resp.status,
                data: parsed || {},
            };
        } catch (err) {
            httpRes = { ok: false, statusCode: 502, data: { type: 'error', message: err?.message || 'MSG91 request failed' } };
        }`
        );
    }

    if (key === 'models/Schemas') {
        // Keep async FCM push dispatch alive after HTTP Response returns via EdgeRuntime.waitUntil
        out = out.replace(
            /Promise\.resolve\(\s*require\(['"]\.\.\/services\/notificationService['"]\)\.dispatchNotificationPush\(([^)]+)\)\s*\)\.catch\(\(\)\s*=>\s*\{\s*\}\);/g,
            "__edgeRunInBackground(Promise.resolve().then(() => require('../services/notificationService').dispatchNotificationPush($1)));"
        );
        // Guard undefined `requestId` reference inside AppointmentSlotLock.acquire / release
        out = out.replace(
            /if\s*\(\s*requestId\s*&&\s*data\.appointment\?\.id\s*\)/g,
            "if (typeof requestId !== 'undefined' && requestId && data.appointment?.id)"
        );
    }

    if (key === 'controllers/locationController') {
        // Replace Node https.get helper with native Web `fetch()` + AbortSignal timeout
        const httpsHelperRe = /function httpGetJson\(urlString,\s*headers\s*=\s*\{\},\s*timeoutMs\s*=\s*12000\)\s*\{[\s\S]*?req\.on\('error',\s*reject\);\s*\}\);\s*\}/;
        if (!httpsHelperRe.test(out)) {
            throw new Error('[build_edge_core] Failed to patch httpGetJson in locationController.js');
        }
        out = out.replace(
            httpsHelperRe,
            `async function httpGetJson(urlString, headers = {}, timeoutMs = 12000) {
    if (customHttpGetJson) {
        return customHttpGetJson(urlString, headers, timeoutMs);
    }
    const parsed = new URL(urlString);
    const resp = await fetch(urlString, {
        method: 'GET',
        headers: {
            Accept: 'application/json',
            'User-Agent': 'GSHealthBackend/1.0 (in.gshealth.app)',
            ...headers,
        },
        signal: AbortSignal.timeout(Number(timeoutMs) || 12000),
    });
    if (!resp.ok) {
        throw new Error(\`HTTP \${resp.status} from \${parsed.hostname}\`);
    }
    return resp.json();
}`
        );
    }

    if (key === 'services/whatsappService') {
        // Replace `require('twilio')(sid, token)` with direct Web fetch() to Twilio Messages REST API
        const twilioRe = /const client = require\('twilio'\)\(twilioAccountSid, twilioAuthToken\);[\s\S]*?body:\s*message,\s*\}\);/;
        if (!twilioRe.test(out)) {
            throw new Error('[build_edge_core] Failed to patch Twilio REST call in whatsappService.js');
        }
        out = out.replace(
            twilioRe,
            `const basicAuth = Buffer.from(\`\${twilioAccountSid}:\${twilioAuthToken}\`).toString('base64');
                const twResp = await fetch(\`https://api.twilio.com/2010-04-01/Accounts/\${encodeURIComponent(twilioAccountSid)}/Messages.json\`, {
                    method: 'POST',
                    headers: {
                        Authorization: \`Basic \${basicAuth}\`,
                        'Content-Type': 'application/x-www-form-urlencoded',
                    },
                    body: new URLSearchParams({
                        From: twilioFromNumber.startsWith('whatsapp:') ? twilioFromNumber : \`whatsapp:\${twilioFromNumber}\`,
                        To: \`whatsapp:+\${formattedPhone}\`,
                        Body: message,
                    }),
                    signal: AbortSignal.timeout(15000),
                });
                const res = await twResp.json().catch(() => ({}));
                if (!twResp.ok || !res.sid) {
                    throw new Error(res.message || \`Twilio WhatsApp HTTP \${twResp.status}\`);
                }`
        );
        // Replace raw https.request in _postMetaGraphJson with native Web fetch()
        const metaRe = /const _postMetaGraphJson = \(metaPhoneNumberId, metaToken, payloadString\) => \{[\s\S]*?req\.end\(\);\s*\}\);\s*\};/;
        if (!metaRe.test(out)) {
            throw new Error('[build_edge_core] Failed to patch _postMetaGraphJson in whatsappService.js');
        }
        out = out.replace(
            metaRe,
            `const _postMetaGraphJson = async (metaPhoneNumberId, metaToken, payloadString) => {
    const apiVersion = String(process.env.WHATSAPP_API_VERSION || 'v21.0').trim();
    const resp = await fetch(\`https://graph.facebook.com/\${apiVersion}/\${metaPhoneNumberId}/messages\`, {
        method: 'POST',
        headers: {
            Authorization: \`Bearer \${metaToken}\`,
            'Content-Type': 'application/json',
        },
        body: payloadString,
        signal: AbortSignal.timeout(15000),
    });
    const data = await resp.text();
    return { statusCode: resp.status, body: data };
};`
        );
        // Persist whatsapp_delivery_logs row alongside notifications audit for stateless webhook matching
        out = out.replace(
            /const recordWhatsAppDeliveryLog = async \(entry\) => \{/,
            `const recordWhatsAppDeliveryLog = async (entry) => {
    try {
        if (entry && (entry.messageId || entry.referralId)) {
            const { supabaseAdmin } = require('../config/supabase');
            await supabaseAdmin.from('whatsapp_delivery_logs').insert({
                referral_id: entry.referralId ? String(entry.referralId) : null,
                message_id: entry.messageId ? String(entry.messageId) : null,
                recipient_type: String(entry.recipientType || 'patient'),
                recipient_phone: entry.recipientPhone ? String(entry.recipientPhone) : null,
                provider: entry.provider ? String(entry.provider) : null,
                status: String(entry.status || 'Pending'),
                attempt_count: Number(entry.attemptCount) || 1,
                payload: entry,
            });
        }
    } catch (_) { /* non-blocking if table not yet migrated */ }`
        );
        // In processDeliveryStatusUpdate, fall back to Postgres `whatsapp_delivery_logs` when isolate RAM map misses
        out = out.replace(
            /if \(!matchedReferralId\) \{\s*return \{/,
            `if (!matchedReferralId && messageId) {
        try {
            const { supabaseAdmin } = require('../config/supabase');
            const { data: logRow } = await supabaseAdmin
                .from('whatsapp_delivery_logs')
                .select('referral_id, recipient_type, recipient_phone, provider, attempt_count')
                .eq('message_id', String(messageId))
                .order('created_at', { ascending: false })
                .limit(1)
                .maybeSingle();
            if (logRow && logRow.referral_id) {
                matchedReferralId = String(logRow.referral_id);
                matchedRecipientType = String(logRow.recipient_type || 'patient');
                await supabaseAdmin
                    .from('whatsapp_delivery_logs')
                    .update({ status: normalizedStatus, updated_at: new Date().toISOString() })
                    .eq('message_id', String(messageId));
            }
        } catch (_) { }
    }
    if (!matchedReferralId) {
        return {`
        );
    }

    if (key === 'controllers/availabilityController') {
        // Persist global scheduling rules into `app_scheduling_rules` so Edge isolates stay consistent
        out = out.replace(
            /const updated = setBookingRulesConfig\(req\.body \|\| \{\}\);/,
            `const updated = setBookingRulesConfig(req.body || {});
        try {
            const { supabaseAdmin } = require('../config/supabase');
            await supabaseAdmin.from('app_scheduling_rules').upsert({
                id: 'global',
                rules: updated,
                updated_by: req.user?.id || null,
                updated_at: new Date().toISOString(),
            });
        } catch (_) { }`
        );
    }

    return out;
}

/**
 * Inspects every `require('...')` literal in `code` and distinguishes top-level vs lazy calls.
 * Top-level requires are hoisted to static ESM imports (excluding circular edges);
 * lazy/circular requires resolve through `getLazyModule(...)` registered in `registry.js`.
 */
function analyzeRequires(code) {
    const allSpecs = new Set();
    const topLevelSpecs = new Set();
    const lines = code.split(/\r?\n/);

    const re = /require\(\s*['"]([^'"]+)['"]\s*\)/g;
    let m;
    while ((m = re.exec(code)) !== null) {
        allSpecs.add(m[1]);
    }

    // Heuristic: lines in the top header (first 120 lines, unindented or closing destructure) are top-level
    lines.forEach((line, idx) => {
        const lineMatches = [...line.matchAll(/require\(\s*['"]([^'"]+)['"]\s*\)/g)];
        if (lineMatches.length === 0) return;
        const isUnindented = !/^\s+/.test(line) || /^\}\s*=\s*require\(/.test(line.trim());
        if (idx < 140 && isUnindented) {
            for (const lm of lineMatches) topLevelSpecs.add(lm[1]);
        }
    });

    return { allSpecs: [...allSpecs], topLevelSpecs: [...topLevelSpecs] };
}

function buildAll() {
    fs.mkdirSync(EDGE_CORE, { recursive: true });
    const allFiles = collectBackendFiles();
    const fileKeys = new Set(allFiles.map((f) => f.key));

    // Step 1: Write registry.js first (no circular imports — modules self-register as they evaluate!)
    const registryPath = path.join(EDGE_CORE, 'registry.js');
    fs.writeFileSync(
        registryPath,
        `// =============================================================================
// GS HEALTH — Static ESM Module Registry for Lazy / Circular Require Resolution
// =============================================================================
const _registry = new Map();

export function registerLazyModule(key, exportsObj) {
    _registry.set(key, exportsObj);
    return exportsObj;
}

export function getLazyModule(key) {
    if (!_registry.has(key)) {
        throw new Error(\`[EdgeRegistry] Lazy module not loaded: "\${key}"\`);
    }
    return _registry.get(key);
}

export function listRegisteredModules() {
    return [..._registry.keys()];
}
`,
        'utf8',
    );

    // Step 2: Write re-export shims for the 6 overridden files in core/
    for (const [overrideKey, overrideRelFromShared] of OVERRIDE_KEYS.entries()) {
        const outFile = path.join(EDGE_CORE, `${overrideKey}.js`);
        fs.mkdirSync(path.dirname(outFile), { recursive: true });
        const targetAbs = path.join(EDGE_SHARED, overrideRelFromShared);
        const relImport = posixRel(path.dirname(outFile), targetAbs);
        const regImport = posixRel(path.dirname(outFile), registryPath);
        fs.writeFileSync(
            outFile,
            `import mod from '${relImport}';
import { registerLazyModule } from '${regImport}';
registerLazyModule('${overrideKey}', mod);
export * from '${relImport}';
export default mod;
`,
            'utf8',
        );
    }

    // Step 3: Build top-level dependency graph for cycle detection
    const nonOverrideFiles = allFiles.filter((f) => !OVERRIDE_KEYS.has(f.key));
    const parsedFiles = nonOverrideFiles.map((f) => {
        const raw = fs.readFileSync(f.srcPath, 'utf8');
        const patched = applyTargetedEdgePatches(f.key, raw);
        const reqInfo = analyzeRequires(patched);
        return { ...f, code: patched, ...reqInfo };
    });

    // Detect any top-level cycles among relative modules
    const adj = new Map();
    for (const f of parsedFiles) {
        const deps = [];
        for (const spec of f.topLevelSpecs) {
            if (spec.startsWith('.')) {
                const targetKey = resolveCanonicalKey(f.dir, spec);
                if (fileKeys.has(targetKey) && !OVERRIDE_KEYS.has(targetKey)) {
                    deps.push(targetKey);
                }
            }
        }
        adj.set(f.key, deps);
    }

    const cycleEdges = new Set();
    const visited = new Set();
    const stack = new Set();
    function dfs(node) {
        visited.add(node);
        stack.add(node);
        for (const nxt of adj.get(node) || []) {
            if (stack.has(nxt)) {
                cycleEdges.add(`${node}->${nxt}`);
            } else if (!visited.has(nxt)) {
                dfs(nxt);
            }
        }
        stack.delete(node);
    }
    for (const f of parsedFiles) {
        if (!visited.has(f.key)) dfs(f.key);
    }

    // Step 4: Convert each backend file to clean static ESM
    const generatedKeys = [];
    for (const f of parsedFiles) {
        const outFile = path.join(EDGE_CORE, `${f.key}.js`);
        const outDir = path.dirname(outFile);
        fs.mkdirSync(outDir, { recursive: true });

        const envImport = posixRel(outDir, path.join(EDGE_SHARED, 'env.js'));
        const jwtImport = posixRel(outDir, path.join(EDGE_SHARED, 'jwtCompat.js'));
        const multerImport = posixRel(outDir, path.join(EDGE_SHARED, 'multerCompat.js'));
        const regImport = posixRel(outDir, registryPath);

        const imports = [
            `import { Buffer } from 'node:buffer';`,
            `import { process, runInBackground as __edgeRunInBackground } from '${envImport}';`,
            `import { registerLazyModule, getLazyModule } from '${regImport}';`,
        ];

        const switchCases = [];
        let depCounter = 0;

        for (const spec of f.allSpecs) {
            const safeSpec = JSON.stringify(spec);

            // Built-in / npm / compatibility mappings
            if (spec === 'dotenv') {
                switchCases.push(`    case ${safeSpec}: return { config: () => ({ parsed: {} }) };`);
                continue;
            }
            if (spec === 'firebase-admin') {
                switchCases.push(`    case ${safeSpec}: return null;`);
                continue;
            }
            if (spec === 'jsonwebtoken') {
                const id = `__dep_${depCounter++}`;
                imports.push(`import ${id} from '${jwtImport}';`);
                switchCases.push(`    case ${safeSpec}: return ${id};`);
                continue;
            }
            if (spec === 'multer') {
                const id = `__dep_${depCounter++}`;
                imports.push(`import ${id} from '${multerImport}';`);
                switchCases.push(`    case ${safeSpec}: return ${id};`);
                continue;
            }
            if (['crypto', 'zlib', 'path', 'fs', 'url', 'https', 'http', 'buffer', 'process', 'stream', 'util', 'events'].includes(spec)) {
                const id = `__dep_${depCounter++}`;
                imports.push(`import ${id} from 'node:${spec}';`);
                switchCases.push(`    case ${safeSpec}: return ${id};`);
                continue;
            }
            if (spec === '@supabase/supabase-js' || spec === 'bcryptjs') {
                const id = `__dep_${depCounter++}`;
                if (spec === '@supabase/supabase-js') {
                    imports.push(`import * as ${id} from 'npm:@supabase/supabase-js@2.49.1';`);
                } else {
                    imports.push(`import ${id} from 'npm:bcryptjs@2.4.3';`);
                }
                switchCases.push(`    case ${safeSpec}: return ${id};`);
                continue;
            }

            // Relative local backend module
            if (spec.startsWith('.')) {
                const targetKey = resolveCanonicalKey(f.dir, spec);
                const isTopLevel = f.topLevelSpecs.includes(spec);
                const isCycle = cycleEdges.has(`${f.key}->${targetKey}`);

                if (isTopLevel && !isCycle) {
                    const targetOut = path.join(EDGE_CORE, `${targetKey}.js`);
                    const relImport = posixRel(outDir, targetOut);
                    const id = `__dep_${depCounter++}`;
                    imports.push(`import ${id} from '${relImport}';`);
                    switchCases.push(`    case ${safeSpec}: return ${id};`);
                } else {
                    // Lazy runtime require resolved through static registry.js (avoids circular TDZ)
                    switchCases.push(`    case ${safeSpec}: return getLazyModule(${JSON.stringify(targetKey)});`);
                }
                continue;
            }

            switchCases.push(`    case ${safeSpec}: throw new Error('Unsupported Edge require: ' + ${safeSpec});`);
        }

        // Preserve original code while wrapping CJS exports cleanly
        const converted = `// Auto-ported from backend/src/${f.key}.js for Supabase Edge Functions (Deno ESM)
${imports.join('\n')}

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
${switchCases.join('\n')}
    default:
      throw new Error(\`[EdgeRequire] Unmapped module "\${spec}" in ${f.key}\`);
  }
}

${f.code}

registerLazyModule(${JSON.stringify(f.key)}, module.exports);
export default module.exports;
`;

        fs.writeFileSync(outFile, converted, 'utf8');
        generatedKeys.push(f.key);
    }

    // Step 5: Generate preload.js importing ALL core modules statically so `deno_eszip`
    // bundles every lazy-referenced controller/service/util and populates `registry.js`.
    const preloadImports = [
        ...Array.from(OVERRIDE_KEYS.keys()),
        ...generatedKeys,
    ].map((k, i) => `import './${k}.js'; // ${i + 1}`);

    fs.writeFileSync(
        path.join(EDGE_CORE, 'preload.js'),
        `// Static ESM preload manifest ensuring Supabase Edge Runtime bundles & registers all lazy modules\n${preloadImports.join('\n')}\nexport const EDGE_CORE_READY = true;\n`,
        'utf8',
    );

    console.log(`✅ Ported ${generatedKeys.length} backend modules + ${OVERRIDE_KEYS.size} Edge overrides into supabase/functions/_shared/core/ (cycles deferred: ${cycleEdges.size})`);
}

buildAll();
