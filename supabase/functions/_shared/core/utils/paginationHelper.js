// Auto-ported from backend/src/utils/paginationHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {

    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/paginationHelper`);
  }
}

/**
 * Reusable Pagination & Projection Helper for GS Health Staging/Production APIs (Phase B).
 *
 * Ensures list endpoints return bounded pages with consistent `pagination` metadata
 * (`page`, `limit`, `total`, `totalPages`, `hasMore`) while preserving existing
 * response shapes (`data`, `records`, `appointments`, etc.) and stripping sensitive
 * or heavy directory fields (`password`, `refresh_tokens`, inline base64 blobs).
 */

const DEFAULT_PAGE_SIZE = 25;
const DEFAULT_DIRECTORY_PAGE_SIZE = 50;
const MAX_PAGE_SIZE = 100;

/**
 * Parses `page` and `limit` query parameters safely with bounded defaults.
 * @param {object} query - Express req.query
 * @param {object} [opts]
 * @param {number} [opts.defaultLimit=50]
 * @param {number} [opts.maxLimit=100]
 * @returns {{ page: number, limit: number, offset: number, hasExplicitPagination: boolean }}
 */
function parsePaginationParams(query = {}, { defaultLimit = DEFAULT_DIRECTORY_PAGE_SIZE, maxLimit = MAX_PAGE_SIZE } = {}) {
    const safeQuery = query && typeof query === 'object' ? query : {};
    const hasExplicitPage = safeQuery.page !== undefined && safeQuery.page !== null && String(safeQuery.page).trim() !== '';
    const hasExplicitLimit = safeQuery.limit !== undefined && safeQuery.limit !== null && String(safeQuery.limit).trim() !== '';

    const parsedPage = Number.parseInt(String(safeQuery.page ?? '1').trim(), 10);
    const parsedLimit = Number.parseInt(String(safeQuery.limit ?? String(defaultLimit)).trim(), 10);

    const page = Number.isFinite(parsedPage) && parsedPage > 0 ? parsedPage : 1;
    const rawLimit = Number.isFinite(parsedLimit) && parsedLimit > 0 ? parsedLimit : defaultLimit;
    const limit = Math.min(Math.max(rawLimit, 1), maxLimit);
    const offset = (page - 1) * limit;

    return {
        page,
        limit,
        offset,
        hasExplicitPagination: hasExplicitPage || hasExplicitLimit,
    };
}

/**
 * Slices an already-filtered/sorted array into a paginated window with metadata.
 * Preserves existing sort order and guarantees `hasMore` & `total` accuracy.
 * @param {Array} items
 * @param {object} params - `{ page, limit }`
 * @returns {{ items: Array, pagination: { page: number, limit: number, total: number, totalPages: number, hasMore: boolean } }}
 */
function paginateArray(items = [], { page = 1, limit = DEFAULT_DIRECTORY_PAGE_SIZE } = {}) {
    const list = Array.isArray(items) ? items : [];
    const total = list.length;
    const safeLimit = Math.max(1, Math.min(MAX_PAGE_SIZE, Number(limit) || DEFAULT_DIRECTORY_PAGE_SIZE));
    const safePage = Math.max(1, Number(page) || 1);
    const totalPages = total === 0 ? 0 : Math.ceil(total / safeLimit);
    const start = (safePage - 1) * safeLimit;
    const sliced = start >= total ? [] : list.slice(start, start + safeLimit);
    const hasMore = start + sliced.length < total;

    return {
        items: sliced,
        pagination: {
            page: safePage,
            limit: safeLimit,
            total,
            totalPages,
            hasMore,
        },
    };
}

/**
 * Removes sensitive auth secrets and inline base64 data URIs from list/directory payloads
 * without mutating the source object.
 * @param {object} record
 * @returns {object}
 */
function stripSensitiveDirectoryFields(record) {
    if (!record || typeof record !== 'object') return record;
    const cleaned = { ...record };
    delete cleaned.password;
    delete cleaned.refresh_tokens;
    delete cleaned.refreshTokens;
    if (typeof cleaned.biometric_token === 'string' && cleaned.biometric_token.trim().toLowerCase().startsWith('data:')) {
        delete cleaned.biometric_token;
    }
    if (typeof cleaned.biometricToken === 'string' && cleaned.biometricToken.trim().toLowerCase().startsWith('data:')) {
        delete cleaned.biometricToken;
    }
    return cleaned;
}

module.exports = {
    DEFAULT_PAGE_SIZE,
    DEFAULT_DIRECTORY_PAGE_SIZE,
    MAX_PAGE_SIZE,
    parsePaginationParams,
    paginateArray,
    stripSensitiveDirectoryFields,
};


registerLazyModule("utils/paginationHelper", module.exports);
export default module.exports;
