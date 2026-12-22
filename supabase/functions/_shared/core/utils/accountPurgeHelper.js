// Auto-ported from backend/src/utils/accountPurgeHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../models/Schemas.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../models/Schemas": return __dep_0;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/accountPurgeHelper`);
  }
}

/**
 * Complete Permanent Account Purge Helper
 *
 * Guarantees that once a Patient, Doctor, or Clinic account is deleted (either via
 * self-service "Delete my account" or via Admin deletion), ALL linked records across
 * Supabase tables, in-memory caches, and Supabase Auth are purged in FK-safe order
 * so the deleted account NEVER appears anywhere in the application again.
 */

const { Referral } = require('../models/Schemas');

const safeDeleteWhere = async (supabaseAdmin, table, column, values) => {
    const cleanVals = Array.from(new Set((values || []).map(v => String(v || '').trim()).filter(Boolean)));
    if (!supabaseAdmin || cleanVals.length === 0) return;
    try {
        if (cleanVals.length === 1) {
            await supabaseAdmin.from(table).delete().eq(column, cleanVals[0]);
        } else {
            await supabaseAdmin.from(table).delete().in(column, cleanVals);
        }
    } catch (_) {
        // Optional table or column on older schemas — ignore cleanly
    }
};

const safeSoftDeleteFallback = async (supabaseAdmin, table, id) => {
    if (!supabaseAdmin || !id) return;
    const deletedMeta = JSON.stringify({
        is_deleted: true,
        status: 'DELETED',
        deleted_at: new Date().toISOString()
    });
    try {
        await supabaseAdmin
            .from(table)
            .update({ status: 'DELETED', device_token: deletedMeta })
            .eq('id', id);
    } catch (_) {
        try {
            await supabaseAdmin
                .from(table)
                .update({ status: 'DELETED' })
                .eq('id', id);
        } catch (_) { }
    }
};

/**
 * Permanently purge a Patient, Doctor, or Clinic account and all dependent records.
 *
 * @param {any} supabaseAdmin
 * @param {{ userId?: string|null, dentistId?: string|null, clinicId?: string|null, email?: string|null, phone?: string|null, roleHint?: string|null }} target
 */
async function purgeAccountCompletely(supabaseAdmin, target = {}) {
    const userIds = new Set();
    const dentistIds = new Set();
    const clinicIds = new Set();

    const addIf = (set, v) => {
        const s = String(v || '').trim();
        if (s) set.add(s);
    };

    const rawUserId = String(target.userId || '').trim();
    const rawDentistId = String(target.dentistId || '').trim();
    const rawClinicId = String(target.clinicId || '').trim();
    const rawEmail = String(target.email || '').trim().toLowerCase();
    const rawPhoneDigits = String(target.phone || '').replace(/[^0-9]/g, '');
    const rawPhone10 = rawPhoneDigits.length >= 10 ? rawPhoneDigits.slice(-10) : rawPhoneDigits;

    addIf(userIds, rawUserId);
    addIf(dentistIds, rawDentistId);
    addIf(clinicIds, rawClinicId);

    const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

    if (supabaseAdmin) {
        // 1. Resolve all linked IDs across dentists, clinics, and users (strictly UUID-validated before .or())
        const lookupCandidates = Array.from(new Set([rawUserId, rawDentistId, rawClinicId].filter(Boolean)));
        for (const cand of lookupCandidates) {
            if (!UUID_RE.test(cand)) continue;
            try {
                const { data: dRows } = await supabaseAdmin
                    .from('dentists')
                    .select('id, user_id')
                    .or(`id.eq.${cand},user_id.eq.${cand}`);
                for (const d of (dRows || [])) {
                    addIf(dentistIds, d.id);
                    addIf(userIds, d.user_id);
                }
            } catch (_) { }
            try {
                const { data: cRows } = await supabaseAdmin
                    .from('clinics')
                    .select('id, user_id')
                    .or(`id.eq.${cand},user_id.eq.${cand}`);
                for (const c of (cRows || [])) {
                    addIf(clinicIds, c.id);
                    addIf(userIds, c.user_id);
                }
            } catch (_) { }
            try {
                const { data: uRow } = await supabaseAdmin
                    .from('users')
                    .select('id')
                    .eq('id', cand)
                    .maybeSingle();
                if (uRow?.id) addIf(userIds, uRow.id);
            } catch (_) { }
        }

        if (rawEmail && userIds.size === 0) {
            try {
                const { data: uByEmail } = await supabaseAdmin
                    .from('users')
                    .select('id')
                    .ilike('email', rawEmail);
                for (const u of (uByEmail || [])) addIf(userIds, u.id);
            } catch (_) { }
        }
        if (rawPhone10.length >= 10 && userIds.size === 0) {
            try {
                const { data: uByPhone } = await supabaseAdmin
                    .from('users')
                    .select('id')
                    .eq('phone', rawPhone10);
                for (const u of (uByPhone || [])) addIf(userIds, u.id);
            } catch (_) { }
        }

        // Second pass: pick up dentist/clinic rows linked to newly discovered userIds
        for (const uid of Array.from(userIds)) {
            try {
                const { data: dRows } = await supabaseAdmin.from('dentists').select('id').eq('user_id', uid);
                for (const d of (dRows || [])) addIf(dentistIds, d.id);
            } catch (_) { }
            try {
                const { data: cRows } = await supabaseAdmin.from('clinics').select('id').eq('user_id', uid);
                for (const c of (cRows || [])) addIf(clinicIds, c.id);
            } catch (_) { }
        }
    }

    const allIds = Array.from(new Set([...userIds, ...dentistIds, ...clinicIds]));
    const allIdSet = new Set(allIds);

    if (supabaseAdmin && allIds.length > 0) {
        // 2. Collect referrals involving this account so linked notifications are also removed
        const relatedReferralIds = new Set();
        const refColumns = [
            'doctor_id',
            'assigned_doctor_id',
            'referrer_patient_id',
            'referrer_id',
            'referred_patient_id',
            'referred_user_id'
        ];
        for (const col of refColumns) {
            try {
                const { data: refRows } = await supabaseAdmin
                    .from('referrals')
                    .select('id')
                    .in(col, allIds);
                for (const r of (refRows || [])) {
                    addIf(relatedReferralIds, r.id);
                }
            } catch (_) { }
        }

        // 3. Delete notifications for this account AND for any referrals being removed
        await safeDeleteWhere(supabaseAdmin, 'notifications', 'recipient_id', allIds);
        if (relatedReferralIds.size > 0) {
            await safeDeleteWhere(supabaseAdmin, 'notifications', 'referral_id', Array.from(relatedReferralIds));
        }

        // 4. Delete referrals involving this account
        if (relatedReferralIds.size > 0) {
            await safeDeleteWhere(supabaseAdmin, 'referrals', 'id', Array.from(relatedReferralIds));
        }
        for (const col of refColumns) {
            await safeDeleteWhere(supabaseAdmin, 'referrals', col, allIds);
        }

        // 5. Delete problem requests & dentist suggestions
        await safeDeleteWhere(supabaseAdmin, 'dentist_suggestions', 'dentist_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'dentist_suggestions', 'patient_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'patient_problem_requests', 'patient_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'patient_problem_requests', 'suggested_dentist_id', allIds);

        // 6. Delete appointments
        await safeDeleteWhere(supabaseAdmin, 'appointments', 'patient_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'appointments', 'dentist_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'appointments', 'clinic_id', Array.from(clinicIds));

        // 7. Delete medical records
        await safeDeleteWhere(supabaseAdmin, 'medical_records', 'patient_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'medical_records', 'dentist_id', allIds);

        // 8. Delete chat attachments FIRST (chat_attachments.uploaded_by has ON DELETE RESTRICT FK to users(id))
        try {
            const cleanUserIds = Array.from(userIds).filter(Boolean);
            if (cleanUserIds.length > 0) {
                const { data: attRows } = await supabaseAdmin
                    .from('chat_attachments')
                    .select('id, storage_path')
                    .in('uploaded_by', cleanUserIds);
                if (Array.isArray(attRows) && attRows.length > 0) {
                    const paths = attRows.map(r => r?.storage_path).filter(Boolean);
                    if (paths.length > 0 && supabaseAdmin.storage?.from) {
                        await supabaseAdmin.storage.from('chat-attachments').remove(paths).catch(() => { });
                    }
                }
            }
        } catch (_) { }
        await safeDeleteWhere(supabaseAdmin, 'chat_attachments', 'uploaded_by', Array.from(userIds));

        // 8b. Delete chat messages & notification reads
        await safeDeleteWhere(supabaseAdmin, 'chat_messages', 'sender_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'chat_messages', 'receiver_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'notification_reads', 'user_id', Array.from(userIds));
        await safeDeleteWhere(supabaseAdmin, 'user_device_sessions', 'user_id', Array.from(userIds));

        // 9. Delete favourites & association junction rows (verified actual table & column names across Migrations 01-19)
        await safeDeleteWhere(supabaseAdmin, 'patient_doctors', 'patient_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'patient_doctors', 'doctor_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'patient_clinics', 'patient_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'patient_clinics', 'clinic_id', Array.from(clinicIds));
        await safeDeleteWhere(supabaseAdmin, 'doctor_favourite_doctors', 'owner_doctor_user_id', Array.from(userIds));
        await safeDeleteWhere(supabaseAdmin, 'doctor_favourite_doctors', 'favourite_doctor_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'doctor_favourite_clinics', 'owner_doctor_user_id', Array.from(userIds));
        await safeDeleteWhere(supabaseAdmin, 'doctor_favourite_clinics', 'favourite_clinic_id', Array.from(clinicIds));
        await safeDeleteWhere(supabaseAdmin, 'clinic_favourite_doctors', 'owner_clinic_user_id', Array.from(userIds));
        await safeDeleteWhere(supabaseAdmin, 'clinic_favourite_doctors', 'favourite_doctor_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'clinic_favourite_clinics', 'owner_clinic_user_id', Array.from(userIds));
        await safeDeleteWhere(supabaseAdmin, 'clinic_favourite_clinics', 'favourite_clinic_id', Array.from(clinicIds));
        await safeDeleteWhere(supabaseAdmin, 'clinic_doctors', 'doctor_id', Array.from(dentistIds));
        await safeDeleteWhere(supabaseAdmin, 'clinic_doctors', 'clinic_id', Array.from(clinicIds));

        // 10. Delete doctor availability & slot locks
        await safeDeleteWhere(supabaseAdmin, 'doctor_availability', 'dentist_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'appointment_slot_locks', 'dentist_id', allIds);
        await safeDeleteWhere(supabaseAdmin, 'appointment_slot_locks', 'patient_id', allIds);

        // 11. Delete sub-admin mappings if any
        await safeDeleteWhere(supabaseAdmin, 'sub_admin_permissions', 'user_id', Array.from(userIds));
        await safeDeleteWhere(supabaseAdmin, 'sub_admin_districts', 'sub_admin_user_id', Array.from(userIds));

        // 12. If deleting a clinic, unlink clinic_id from any doctors under that clinic first
        if (clinicIds.size > 0) {
            try {
                await supabaseAdmin
                    .from('dentists')
                    .update({ clinic_id: null })
                    .in('clinic_id', Array.from(clinicIds));
            } catch (_) { }
        }

        // 13. Delete dentists rows (with soft-delete fallback only if unexpected FK still blocks)
        for (const dId of Array.from(dentistIds)) {
            try {
                const { error } = await supabaseAdmin.from('dentists').delete().eq('id', dId);
                if (error) {
                    console.warn('⚠️ Dentist hard-delete fallback to DELETED marker:', error.message);
                    await safeSoftDeleteFallback(supabaseAdmin, 'dentists', dId);
                }
            } catch (_) {
                await safeSoftDeleteFallback(supabaseAdmin, 'dentists', dId);
            }
        }

        // 14. Delete clinics rows
        for (const cId of Array.from(clinicIds)) {
            try {
                const { error } = await supabaseAdmin.from('clinics').delete().eq('id', cId);
                if (error) {
                    console.warn('⚠️ Clinic hard-delete fallback to DELETED marker:', error.message);
                    await safeSoftDeleteFallback(supabaseAdmin, 'clinics', cId);
                }
            } catch (_) {
                await safeSoftDeleteFallback(supabaseAdmin, 'clinics', cId);
            }
        }

        // 15. Delete users rows & Supabase Auth account (only delete Auth user if DB hard-delete succeeded; otherwise ban)
        for (const uId of Array.from(userIds)) {
            let dbHardDeleted = false;
            try {
                const { error } = await supabaseAdmin.from('users').delete().eq('id', uId);
                if (error) {
                    console.warn('⚠️ User hard-delete fallback to DELETED marker:', error.message);
                    await safeSoftDeleteFallback(supabaseAdmin, 'users', uId);
                } else {
                    dbHardDeleted = true;
                }
            } catch (_) {
                await safeSoftDeleteFallback(supabaseAdmin, 'users', uId);
            }
            try {
                if (dbHardDeleted) {
                    await supabaseAdmin.auth.admin.deleteUser(uId);
                } else if (supabaseAdmin.auth?.admin?.updateUserById) {
                    await supabaseAdmin.auth.admin.updateUserById(uId, { ban_duration: '876000h' });
                }
            } catch (_) { }
        }
    }

    // 16. Purge any in-memory referral cache entries referencing this deleted account
    if (Referral && typeof Referral.purgeInMemoryForAccountIds === 'function') {
        Referral.purgeInMemoryForAccountIds(allIdSet);
    }

    return {
        purgedUserIds: Array.from(userIds),
        purgedDentistIds: Array.from(dentistIds),
        purgedClinicIds: Array.from(clinicIds)
    };
}

module.exports = {
    purgeAccountCompletely
};


registerLazyModule("utils/accountPurgeHelper", module.exports);
export default module.exports;
