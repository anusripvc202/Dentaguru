// Auto-ported from backend/src/utils/accountStatusHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {

    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/accountStatusHelper`);
  }
}

/**
 * Centralized Account Status & Deletion Eligibility Helper
 *
 * Cleanly distinguishes:
 * 1. ACTIVE accounts                -> Eligible for referrals (subject to normal availability rules)
 * 2. TEMPORARILY DEACTIVATED        -> Follows existing eligibility/availability policy; NOT treated as permanently deleted
 * 3. DELETED (soft or permanent)    -> Strictly excluded from referral searches, favourites, suggestions, and new referrals
 *
 * Historical referral records are NEVER deleted or mutated by this helper.
 */

const DELETED_ACCOUNT_STATUSES = new Set([
    'DELETED',
    'PERMANENTLY_DELETED',
    'SOFT_DELETED',
    'ACCOUNT_DELETED',
    'REMOVED',
    'PURGED'
]);

const TEMPORARILY_DEACTIVATED_STATUSES = new Set([
    'INACTIVE',
    'DEACTIVATED',
    'SUSPENDED',
    'BLOCKED',
    'DISABLED'
]);

function parseMetadataJson(raw) {
    if (!raw || typeof raw !== 'string') return {};
    const trimmed = raw.trim();
    if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return {};
    try {
        const parsed = JSON.parse(trimmed);
        return parsed && typeof parsed === 'object' ? parsed : {};
    } catch (_) {
        return {};
    }
}

function getRecordMeta(record) {
    if (!record || typeof record !== 'object') return {};
    const dt = parseMetadataJson(record.device_token);
    const bt = parseMetadataJson(record.biometric_token);
    return { ...bt, ...dt };
}

function normalizeUpper(val) {
    return String(val ?? '').trim().toUpperCase();
}

/**
 * Returns true ONLY if the record explicitly indicates a soft-deleted / permanently-deleted account.
 * Temporarily deactivated / suspended / inactive accounts return false.
 */
function isRecordDeleted(record) {
    if (!record || typeof record !== 'object') return false;

    const meta = getRecordMeta(record);

    // 1. Explicit boolean deletion flags
    if (
        record.is_deleted === true ||
        record.isDeleted === true ||
        record.deleted === true ||
        meta.is_deleted === true ||
        meta.isDeleted === true ||
        meta.deleted === true
    ) {
        return true;
    }

    // 2. Explicit deletion timestamp flags
    const deletedAt = record.deleted_at ?? record.deletedAt ?? meta.deleted_at ?? meta.deletedAt ?? null;
    if (deletedAt !== null && deletedAt !== undefined && String(deletedAt).trim() !== '') {
        return true;
    }

    // 3. Explicit deletion status values (distinct from temporarily deactivated statuses)
    const statusCandidates = [
        record.status,
        record.account_status,
        record.accountStatus,
        record.verification_status,
        record.verificationStatus,
        meta.status,
        meta.account_status,
        meta.accountStatus
    ];

    for (const candidate of statusCandidates) {
        const upper = normalizeUpper(candidate);
        if (upper && DELETED_ACCOUNT_STATUSES.has(upper)) {
            return true;
        }
    }

    return false;
}

/**
 * Returns true if the record is temporarily deactivated / inactive / suspended (and NOT deleted).
 */
function isTemporarilyDeactivated(record) {
    if (!record || typeof record !== 'object') return false;
    if (isRecordDeleted(record)) return false;

    const meta = getRecordMeta(record);
    const statusCandidates = [
        record.status,
        record.account_status,
        record.accountStatus,
        record.verification_status,
        record.verificationStatus,
        meta.status,
        meta.account_status,
        meta.accountStatus
    ];

    for (const candidate of statusCandidates) {
        const upper = normalizeUpper(candidate);
        if (upper && TEMPORARILY_DEACTIVATED_STATUSES.has(upper)) {
            return true;
        }
    }
    return false;
}

/**
 * Returns canonical account state: 'DELETED' | 'DEACTIVATED' | 'ACTIVE'
 */
function getAccountDeletionState(record, { missingMeansDeleted = false } = {}) {
    if (!record) {
        return missingMeansDeleted ? 'DELETED' : 'ACTIVE';
    }
    if (isRecordDeleted(record)) return 'DELETED';
    if (isTemporarilyDeactivated(record)) return 'DEACTIVATED';
    return 'ACTIVE';
}

function isPatientAccountDeleted(userRecord, { missingMeansDeleted = false } = {}) {
    if (!userRecord) return Boolean(missingMeansDeleted);
    return isRecordDeleted(userRecord);
}

function isDoctorAccountDeleted(doctorRecord, linkedUser = undefined, { userLookupPerformed = false } = {}) {
    if (!doctorRecord) return true;
    if (isRecordDeleted(doctorRecord)) return true;
    if (doctorRecord.users && isRecordDeleted(doctorRecord.users)) return true;
    if (linkedUser && isRecordDeleted(linkedUser)) return true;

    const docUserId = String(doctorRecord.user_id || doctorRecord.userId || '').trim();
    if (userLookupPerformed && docUserId && !linkedUser) {
        // The linked user account was permanently deleted from users table
        return true;
    }

    return false;
}

function isClinicAccountDeleted(clinicRecord, linkedUser = undefined, { userLookupPerformed = false } = {}) {
    if (!clinicRecord) return true;
    if (isRecordDeleted(clinicRecord)) return true;
    if (clinicRecord.users && isRecordDeleted(clinicRecord.users)) return true;
    if (linkedUser && isRecordDeleted(linkedUser)) return true;

    const clinicUserId = String(clinicRecord.user_id || clinicRecord.userId || '').trim();
    if (userLookupPerformed && clinicUserId && !linkedUser) {
        // The linked clinic owner user account was permanently deleted
        return true;
    }

    return false;
}

module.exports = {
    DELETED_ACCOUNT_STATUSES,
    TEMPORARILY_DEACTIVATED_STATUSES,
    isRecordDeleted,
    isTemporarilyDeactivated,
    getAccountDeletionState,
    isPatientAccountDeleted,
    isDoctorAccountDeleted,
    isClinicAccountDeleted
};


registerLazyModule("utils/accountStatusHelper", module.exports);
export default module.exports;
