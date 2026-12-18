// Auto-ported from backend/src/utils/patientLanguageHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {

    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/patientLanguageHelper`);
  }
}

/**
 * Canonical Patient Preferred Language Helper
 *
 * Extracts a patient's actual selected language(s) strictly from the patient's own
 * user record and device_token JSON metadata.
 *
 * Guarantees:
 * - Never defaults to or assumes 'English' when a patient has not selected a language.
 * - Supports both single and multiple languages (array or delimited string).
 * - Deduplicates case-insensitively while preserving display casing and selection order.
 * - Never reads from a doctor/dentist record.
 */

const PLACEHOLDER_VALUES = new Set([
    '',
    'null',
    'undefined',
    'none',
    'n/a',
    'na',
    'not provided',
    'not specified',
    'language not provided',
    'unknown',
    '-',
]);

function parseDeviceTokenMeta(rawToken) {
    if (!rawToken || typeof rawToken !== 'string') return {};
    const trimmed = rawToken.trim();
    if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return {};
    try {
        const parsed = JSON.parse(trimmed);
        return parsed && typeof parsed === 'object' ? parsed : {};
    } catch (_) {
        return {};
    }
}

function parseLanguageList(raw) {
    if (raw === null || raw === undefined) return [];
    const items = [];
    if (Array.isArray(raw)) {
        for (const entry of raw) {
            if (typeof entry === 'string') {
                const entryTrimmed = entry.trim();
                if (!entryTrimmed || PLACEHOLDER_VALUES.has(entryTrimmed.toLowerCase())) continue;
                items.push(...entryTrimmed.split(/[,;/|]+/));
            } else if (entry !== null && entry !== undefined) {
                items.push(String(entry));
            }
        }
    } else if (typeof raw === 'string') {
        const trimmed = raw.trim();
        if (!trimmed || PLACEHOLDER_VALUES.has(trimmed.toLowerCase())) return [];
        if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
            try {
                const parsed = JSON.parse(trimmed);
                if (Array.isArray(parsed)) {
                    return parseLanguageList(parsed);
                }
            } catch (_) { }
        }
        items.push(...trimmed.split(/[,;/|]+/));
    } else {
        items.push(String(raw));
    }

    const seen = new Set();
    const result = [];
    for (const item of items) {
        const clean = String(item || '').replace(/\s+/g, ' ').trim();
        const lower = clean.toLowerCase();
        if (!clean || PLACEHOLDER_VALUES.has(lower)) continue;
        if (!seen.has(lower)) {
            seen.add(lower);
            result.push(clean);
        }
    }
    return result;
}

/**
 * Extracts normalized language information strictly from a patient user record.
 *
 * @param {object|null|undefined} userRow - Patient row from `users` table (or enriched patient map)
 * @param {object} [options]
 * @param {object|null} [options.overrideMeta] - Pre-parsed device_token metadata if already parsed
 * @param {string[]|string} [options.fallbackLanguages] - Optional explicit patient-side fallback languages
 * @param {string} [options.fallbackPreferredLanguage] - Optional explicit patient-side fallback preferredLanguage
 * @returns {{ languages: string[], preferredLanguages: string[], preferredLanguage: string, hasLanguage: boolean }}
 */
function extractPatientLanguageInfo(userRow, options = {}) {
    const user = userRow && typeof userRow === 'object' ? userRow : {};
    const meta = options?.overrideMeta && typeof options.overrideMeta === 'object'
        ? options.overrideMeta
        : parseDeviceTokenMeta(user.device_token);

    // Priority 1: Explicit languages array/string on patient record or patient device_token metadata
    let languages = parseLanguageList(user.languages);
    if (languages.length === 0) {
        languages = parseLanguageList(meta.languages);
    }

    // Priority 2: Explicit preferred_language / preferredLanguage on patient record or metadata
    if (languages.length === 0) {
        const singlePref =
            user.preferred_language ??
            user.preferredLanguage ??
            meta.preferredLanguage ??
            meta.preferred_language ??
            null;
        languages = parseLanguageList(singlePref);
    }

    // Priority 3: Optional explicit patient-side fallback passed by caller (still strictly patient data)
    if (languages.length === 0 && options?.fallbackLanguages !== undefined) {
        languages = parseLanguageList(options.fallbackLanguages);
    }
    if (languages.length === 0 && options?.fallbackPreferredLanguage !== undefined) {
        languages = parseLanguageList(options.fallbackPreferredLanguage);
    }

    const preferredLanguage = languages.join(', ');

    return {
        languages,
        preferredLanguages: [...languages],
        preferredLanguage,
        hasLanguage: languages.length > 0,
    };
}

module.exports = {
    parseLanguageList,
    extractPatientLanguageInfo,
    parseDeviceTokenMeta,
};


registerLazyModule("utils/patientLanguageHelper", module.exports);
export default module.exports;
