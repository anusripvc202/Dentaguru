// Auto-ported from backend/src/services/whatsappService.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from 'node:https';
import __dep_1 from './otpStoreService.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "https": return __dep_0;
    case "./otpStoreService": return __dep_1;
    case "../models/Schemas": return getLazyModule("models/Schemas");
    case "../config/supabase": return getLazyModule("config/supabase");
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in services/whatsappService`);
  }
}

/**
 * GS HEALTH / DentaGuru WhatsApp Notification Service
 *
 * - Delivers real-time WhatsApp notifications via configured Meta WhatsApp Business Cloud API
 *   (with approved template support where configured) or Twilio WhatsApp API.
 * - Keeps all API credentials strictly server-side in environment variables.
 * - Tracks messageId, recipient, delivery status, provider, timestamp, and attemptCount.
 * - Retries transient failures safely with strict deduplication (no duplicate messages).
 * - NEVER claims a message was "Delivered" unless provider delivery status confirms it.
 * - NEVER includes patient medical records or sensitive clinical history in WhatsApp messages.
 */

const https = require('https');
const { isOnScreenOtpTestMode } = require('./otpStoreService');

const _recentDispatches = new Map();
const _deliveryAuditByReferral = new Map();
const _recipientAuditByReferral = new Map();
let _customProviderTransportForTesting = null;

function setProviderTransportForTesting(fn) {
    _customProviderTransportForTesting = typeof fn === 'function' ? fn : null;
}

function clearDispatchCacheForTesting() {
    _recentDispatches.clear();
    _deliveryAuditByReferral.clear();
    _recipientAuditByReferral.clear();
    _appointmentConfirmedAudit.clear();
}

/**
 * Format clean phone number with standard country code (default 91 if 10 digits)
 */
const formatPhoneNumber = (phone) => {
    if (!phone) return '';
    const digits = String(phone).replace(/[^0-9]/g, '');
    if (digits.length === 10) return `91${digits}`;
    if (digits.length === 11 && digits.startsWith('0')) return `91${digits.slice(1)}`;
    return digits;
};

/**
 * Validates and normalizes a patient mobile number with country code for WhatsApp E.164 dispatch.
 */
const validateAndFormatWhatsAppPhone = (phone) => {
    const raw = String(phone || '').trim();
    if (!raw) {
        return {
            valid: false,
            formatted: '',
            e164: '',
            error: 'Referred patient mobile number is missing.',
        };
    }
    const rawDigits = raw.replace(/[^0-9]/g, '');
    if (rawDigits.length < 10) {
        return {
            valid: false,
            formatted: '',
            e164: '',
            error: 'Invalid patient mobile number. Must contain at least 10 digits with country code.',
        };
    }
    if (rawDigits.length === 10 && !/^[6-9]\d{9}$/.test(rawDigits)) {
        return {
            valid: false,
            formatted: '',
            e164: '',
            error: 'Invalid 10-digit Indian mobile number. Please include a valid country code if international.',
        };
    }
    const formatted = formatPhoneNumber(raw);
    if (!/^[1-9]\d{9,14}$/.test(formatted)) {
        return {
            valid: false,
            formatted: '',
            e164: '',
            error: 'Invalid mobile number or country code format for WhatsApp (expected 10–15 digits in E.164 format).',
        };
    }
    return {
        valid: true,
        formatted,
        e164: `+${formatted}`,
        error: null,
    };
};

/**
 * Builds a direct WhatsApp click-to-chat fallback URL (`https://wa.me/<phone>?text=...`)
 * for manual doctor sharing when the backend WhatsApp Business API is unavailable.
 */
const buildWhatsAppManualShareUrl = (phone, message) => {
    const check = validateAndFormatWhatsAppPhone(phone);
    if (!check.valid) return '';
    const encodedText = encodeURIComponent(String(message || '').trim());
    return `https://wa.me/${check.formatted}${encodedText ? `?text=${encodedText}` : ''}`;
};

const isWhatsAppProviderConfigured = () => {
    const hasTwilio = Boolean(String(process.env.TWILIO_ACCOUNT_SID || '').trim() && String(process.env.TWILIO_AUTH_TOKEN || '').trim());
    const hasMeta = Boolean(String(process.env.WHATSAPP_API_TOKEN || '').trim() && String(process.env.WHATSAPP_PHONE_NUMBER_ID || '').trim());
    return hasTwilio || hasMeta;
};

const getActiveProviderName = () => {
    if (String(process.env.WHATSAPP_API_TOKEN || '').trim() && String(process.env.WHATSAPP_PHONE_NUMBER_ID || '').trim()) return 'meta_cloud_api';
    if (String(process.env.TWILIO_ACCOUNT_SID || '').trim() && String(process.env.TWILIO_AUTH_TOKEN || '').trim()) return 'twilio_whatsapp';
    return 'none';
};

const isLiveWhatsAppAllowedInTesting = () => {
    return String(process.env.WHATSAPP_ALLOW_LIVE_IN_STAGING || '').trim().toLowerCase() === 'true';
};

const getStagingWhatsAppAllowlist = () => {
    const raw = String(process.env.WHATSAPP_TEST_ALLOWLIST || '').trim();
    if (!raw) return [];
    return raw
        .split(/[,\s;]+/)
        .map((n) => formatPhoneNumber(n))
        .filter((n) => n.length >= 10);
};

/**
 * Credential-free diagnostic summary of backend WhatsApp Business API configuration.
 * NEVER exposes tokens, phone number IDs, or account secrets.
 */
const getWhatsAppConfigHealth = () => {
    const hasMetaToken = Boolean(String(process.env.WHATSAPP_API_TOKEN || '').trim());
    const hasMetaPhoneId = Boolean(String(process.env.WHATSAPP_PHONE_NUMBER_ID || '').trim());
    const hasMetaWabaId = Boolean(String(process.env.WHATSAPP_BUSINESS_ACCOUNT_ID || '').trim());
    const hasTwilio = Boolean(String(process.env.TWILIO_ACCOUNT_SID || '').trim() && String(process.env.TWILIO_AUTH_TOKEN || '').trim());
    const acceptedTemplateName = String(process.env.WHATSAPP_REFERRAL_ACCEPTED_TEMPLATE_NAME || '').trim();
    const webhookConfigured = Boolean(String(process.env.WHATSAPP_WEBHOOK_VERIFY_TOKEN || '').trim());
    const configured = (hasMetaToken && hasMetaPhoneId) || hasTwilio;
    const provider = getActiveProviderName();
    const testingModeActive = isOnScreenOtpTestMode();
    const allowLiveInStaging = isLiveWhatsAppAllowedInTesting();
    const testingModeBlocked = testingModeActive && !allowLiveInStaging;
    const allowlist = getStagingWhatsAppAllowlist();

    const missingEnvVars = [];
    if (!hasTwilio) {
        if (!hasMetaToken) missingEnvVars.push('WHATSAPP_API_TOKEN');
        if (!hasMetaPhoneId) missingEnvVars.push('WHATSAPP_PHONE_NUMBER_ID');
        if (!hasMetaWabaId) missingEnvVars.push('WHATSAPP_BUSINESS_ACCOUNT_ID');
        if (!acceptedTemplateName) missingEnvVars.push('WHATSAPP_REFERRAL_ACCEPTED_TEMPLATE_NAME');
        if (!webhookConfigured) missingEnvVars.push('WHATSAPP_WEBHOOK_VERIFY_TOKEN');
    }

    return {
        configured,
        provider,
        readyForDirectSend: configured && !testingModeBlocked,
        testingModeActive,
        testingModeBlocked,
        allowLiveInStaging,
        templateConfigured: Boolean(acceptedTemplateName),
        webhookConfigured,
        businessAccountConfigured: hasMetaWabaId,
        testAllowlistCount: allowlist.length,
        missingEnvVars,
    };
};

/**
 * Formats a doctor name cleanly without duplicating "Dr.".
 */
const normalizeDoctorDisplayName = (doctorName) => {
    let cleanDoc = String(doctorName || '').trim();
    if (!cleanDoc) return 'Specialist Doctor';
    while (
        cleanDoc.toLowerCase().startsWith('dr. dr.') ||
        cleanDoc.toLowerCase().startsWith('dr. dr ') ||
        cleanDoc.toLowerCase().startsWith('dr dr ')
    ) {
        cleanDoc = cleanDoc.substring(3).trim();
        if (cleanDoc.startsWith('.')) cleanDoc = cleanDoc.substring(1).trim();
    }
    return (cleanDoc.toLowerCase().startsWith('dr.') || cleanDoc.toLowerCase().startsWith('dr '))
        ? cleanDoc
        : `Dr. ${cleanDoc}`;
};

/**
 * Sanitizes referral reason so no sensitive medical records, lab values, or URLs/files leak into WhatsApp.
 */
const sanitizePublicReferralReason = (rawReason) => {
    const clean = String(rawReason || '')
        .replace(/\|\s*Friend Email:.*$/i, '')
        .replace(/https?:\/\/\S+/gi, '')
        .replace(/\s+/g, ' ')
        .trim();
    if (!clean) return 'Specialist consultation requested.';
    const lower = clean.toLowerCase();
    // Redact if clinical text looks like raw diagnostic/lab/prescription details
    if (
        lower.includes('prescription') ||
        lower.includes('lab report') ||
        lower.includes('blood report') ||
        lower.includes('hiv') ||
        lower.includes('biopsy') ||
        lower.includes('medical record') ||
        clean.length > 140
    ) {
        return 'Specialist consultation requested.';
    }
    return clean;
};

/**
 * Builds an official Google Maps URL from exact destination clinic coordinates (and optional Google Place ID).
 * Returns '' if coordinates are unavailable — never fabricates a hardcoded Hyderabad link.
 */
const buildClinicGoogleMapsUrl = ({ latitude, longitude, placeId, clinicName }) => {
    const lat = Number(latitude);
    const lng = Number(longitude);
    if (!Number.isFinite(lat) || !Number.isFinite(lng) || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
        return '';
    }
    const latStr = lat.toFixed(6);
    const lngStr = lng.toFixed(6);
    const cleanPlaceId = String(placeId || '').trim();
    const isGooglePlaceId = cleanPlaceId.length > 0 && !cleanPlaceId.toLowerCase().startsWith('osm:');
    if (isGooglePlaceId) {
        const queryVal = String(clinicName || '').trim() || `${latStr},${lngStr}`;
        return `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(queryVal)}&query_place_id=${encodeURIComponent(cleanPlaceId)}`;
    }
    return `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(`${latStr},${lngStr}`)}`;
};

/**
 * Builds the exact professional GS Health Referral WhatsApp message.
 * Populates all values dynamically from actual referral, doctor, and destination clinic records.
 */
const buildNewReferralWhatsAppMessage = ({
    referredPatientName,
    referralId,
    referrerName,
    doctorName,
    doctorSpecialty,
    clinicName,
    clinicAddress,
    clinicContactNumber,
    referralReason,
    clinicMapsUrl,
    preferredDate,
    preferredTime,
    consultationMode,
    referralStatus,
}) => {
    const patientLabel = String(referredPatientName || 'Patient').trim() || 'Patient';
    const refIdLabel = String(referralId || 'REF-PENDING').trim() || 'REF-PENDING';
    const referrerLabel = String(referrerName || 'GS Health').trim() || 'GS Health';
    const doctorLabel = normalizeDoctorDisplayName(doctorName);
    const specialtyLabel = String(doctorSpecialty || 'Specialist Consultation').trim() || 'Specialist Consultation';
    const clinicLabel = String(clinicName || '').trim() || 'Independent Practice';
    const addressLabel = String(clinicAddress || '').trim() || 'Clinic Address Not Available';
    const contactLabel = String(clinicContactNumber || '').trim() || 'Not Available';
    const reasonLabel = sanitizePublicReferralReason(referralReason);
    const mapsLabel = String(clinicMapsUrl || '').trim();
    const prefDateLabel = String(preferredDate || '').trim();
    const prefTimeLabel = String(preferredTime || '').trim();
    const modeLabel = String(consultationMode || '').trim();
    const statusLabel = String(referralStatus || '').trim();

    const lines = [
        `Hello ${patientLabel},`,
        '',
        'You have been referred through GS Health.',
        '',
        'Referral Details:',
        '',
        `Referral ID: ${refIdLabel}`,
        `Referred By: ${referrerLabel}`,
        `Specialist Doctor: ${doctorLabel}`,
        `Speciality: ${specialtyLabel}`,
        `Clinic / Hospital: ${clinicLabel}`,
        `Clinic Address: ${addressLabel}`,
        `Contact Number: ${contactLabel}`,
    ];

    if (prefDateLabel || prefTimeLabel) {
        const slotText = [prefDateLabel, prefTimeLabel].filter(Boolean).join(' at ');
        lines.push(`Preferred Slot: ${slotText}${modeLabel ? ` (${modeLabel})` : ''}`);
    }
    if (statusLabel) {
        lines.push(`Referral Status: ${statusLabel}`);
    }

    lines.push(
        '',
        `Referral Reason: ${reasonLabel}`,
        '',
        'Please contact the clinic or use the location link below to find directions.'
    );

    if (mapsLabel) {
        lines.push('');
        lines.push(`Clinic Location: ${mapsLabel}`);
    }

    lines.push('');
    lines.push('Thank you,');
    lines.push('GS Health Team');

    return lines.join('\n');
};

/**
 * Persists WhatsApp delivery audit metadata (in-memory + existing `notifications` table, zero SQL migrations needed).
 */
const recordWhatsAppDeliveryLog = async (referralDbId, auditEntry, recipientType = 'patient') => {
    if (!referralDbId || !auditEntry) return;
    const cleanId = String(referralDbId).trim();
    const roleKey = String(recipientType || 'patient').trim().toLowerCase();
    const record = {
        referralId: cleanId,
        recipientType: roleKey,
        recipient: String(auditEntry.recipient || '').trim(),
        whatsappStatus: String(auditEntry.whatsappStatus || 'Pending').trim(),
        deliveryMethod: String(auditEntry.deliveryMethod || (auditEntry.provider && auditEntry.provider !== 'none' ? 'whatsapp_business_api' : 'none')).trim(),
        messageId: String(auditEntry.messageId || '').trim(),
        provider: String(auditEntry.provider || 'none').trim(),
        apiStatusCode: auditEntry.apiStatusCode != null ? Number(auditEntry.apiStatusCode) : null,
        apiResponseSummary: String(auditEntry.apiResponseSummary || '').trim(),
        templateName: String(auditEntry.templateName || '').trim(),
        messageType: String(auditEntry.messageType || '').trim(),
        acceptedByDoctorName: String(auditEntry.acceptedByDoctorName || '').trim(),
        appointmentId: String(auditEntry.appointmentId || '').trim(),
        timestamp: auditEntry.timestamp || new Date().toISOString(),
        attemptCount: Number(auditEntry.attemptCount || 0),
        error: auditEntry.error ? String(auditEntry.error) : null,
        failureReason: auditEntry.failureReason ? String(auditEntry.failureReason) : (auditEntry.error ? String(auditEntry.error) : null),
        deliveryConfirmed: auditEntry.whatsappStatus === 'Delivered',
    };
    if (roleKey === 'patient') {
        _deliveryAuditByReferral.set(cleanId, record);
    }
    const existingRecipients = _recipientAuditByReferral.get(cleanId) || {};
    existingRecipients[roleKey] = record;
    _recipientAuditByReferral.set(cleanId, existingRecipients);

    try {
        const { Notification } = require('../models/Schemas');
        await Notification.create({
            recipient_role: 'SystemAudit',
            recipient_id: cleanId,
            referral_id: cleanId,
            type: roleKey === 'patient' ? 'WHATSAPP_DELIVERY_LOG' : `WHATSAPP_DELIVERY_LOG_${roleKey.toUpperCase()}`,
            title: `WhatsApp (${roleKey}) ${record.whatsappStatus}`,
            message: JSON.stringify(record),
        });
    } catch (_) {
        // Non-fatal: in-memory map still preserves receipt
    }
};

const getWhatsAppDeliverySummaryForReferral = async (referralDbId) => {
    if (!referralDbId) return {};
    const cleanId = String(referralDbId).trim();
    const cached = _recipientAuditByReferral.get(cleanId);
    if (cached && Object.keys(cached).length > 0) {
        return { ...cached };
    }
    const summary = {};
    try {
        const { supabaseAdmin } = require('../config/supabase');
        const { data, error } = await supabaseAdmin
            .from('notifications')
            .select('type, message, created_at')
            .eq('referral_id', cleanId)
            .like('type', 'WHATSAPP_DELIVERY_LOG%')
            .order('created_at', { ascending: false })
            .limit(12);
        if (!error && Array.isArray(data)) {
            for (const row of data) {
                if (!row?.message) continue;
                try {
                    const parsed = JSON.parse(row.message);
                    if (parsed && typeof parsed === 'object') {
                        const rType = String(
                            parsed.recipientType ||
                            (row.type === 'WHATSAPP_DELIVERY_LOG'
                                ? 'patient'
                                : String(row.type || '').replace(/^WHATSAPP_DELIVERY_LOG_/i, '').toLowerCase())
                        ).trim().toLowerCase() || 'patient';
                        if (!summary[rType]) {
                            summary[rType] = parsed;
                        }
                    }
                } catch (_) { }
            }
            if (Object.keys(summary).length > 0) {
                _recipientAuditByReferral.set(cleanId, summary);
                if (summary.patient && !_deliveryAuditByReferral.has(cleanId)) {
                    _deliveryAuditByReferral.set(cleanId, summary.patient);
                }
            }
        }
    } catch (_) { }
    return summary;
};

const getLatestWhatsAppDeliveryLog = async (referralDbId) => {
    if (!referralDbId) return null;
    const cleanId = String(referralDbId).trim();
    if (_deliveryAuditByReferral.has(cleanId)) {
        return _deliveryAuditByReferral.get(cleanId);
    }
    try {
        const { supabaseAdmin } = require('../config/supabase');
        const { data, error } = await supabaseAdmin
            .from('notifications')
            .select('message, created_at')
            .eq('referral_id', cleanId)
            .eq('type', 'WHATSAPP_DELIVERY_LOG')
            .order('created_at', { ascending: false })
            .limit(1);
        if (!error && Array.isArray(data) && data.length > 0 && data[0]?.message) {
            const parsed = JSON.parse(data[0].message);
            if (parsed && typeof parsed === 'object') {
                _deliveryAuditByReferral.set(cleanId, parsed);
                return parsed;
            }
        }
    } catch (_) { }
    return null;
};

const _postMetaGraphJson = async (metaPhoneNumberId, metaToken, payloadString) => {
    const apiVersion = String(process.env.WHATSAPP_API_VERSION || 'v21.0').trim();
    const resp = await fetch(`https://graph.facebook.com/${apiVersion}/${metaPhoneNumberId}/messages`, {
        method: 'POST',
        headers: {
            Authorization: `Bearer ${metaToken}`,
            'Content-Type': 'application/json',
        },
        body: payloadString,
        signal: AbortSignal.timeout(15000),
    });
    const data = await resp.text();
    return { statusCode: resp.status, body: data };
};

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * Generic dispatcher for WhatsApp notifications.
 * - Uses configured Meta WhatsApp Cloud API (approved template when configured, else text) or Twilio WhatsApp.
 * - Supports safe retries for transient failures without duplicate sends.
 * - Never simulates or claims "Delivered" unless provider webhook confirms delivery.
 */
const dispatchWhatsApp = async ({
    to,
    message,
    templateName,
    approvedTemplateName,
    templateParameters,
    dedupKey,
    maxRetries = 2,
    allowInTestMode = false,
}) => {
    const timestamp = new Date().toISOString();
    const phoneCheck = validateAndFormatWhatsAppPhone(to);
    const formattedPhone = phoneCheck.formatted;
    const displayRecipient = phoneCheck.e164;
    const fallbackWaMeUrl = phoneCheck.valid ? buildWhatsAppManualShareUrl(formattedPhone, message) : '';

    if (!phoneCheck.valid) {
        console.warn(`⚠️ WhatsApp dispatch: ${phoneCheck.error}`);
        return {
            success: false,
            providerConfigured: isWhatsAppProviderConfigured(),
            provider: getActiveProviderName(),
            deliveryMethod: 'whatsapp_business_api',
            whatsappStatus: 'InvalidPhone',
            deliveryConfirmed: false,
            recipient: displayRecipient,
            messageId: '',
            apiStatusCode: 400,
            apiResponseSummary: phoneCheck.error,
            timestamp,
            attemptCount: 0,
            error: phoneCheck.error,
            failureReason: phoneCheck.error,
            waMeUrl: '',
            messagePreview: message,
        };
    }

    const effectiveDedup = dedupKey ? `${formattedPhone}|${templateName || 'Custom'}|${dedupKey}` : null;
    if (effectiveDedup) {
        const prev = _recentDispatches.get(effectiveDedup);
        if (prev && Date.now() - prev.ts < 5 * 60 * 1000 && prev.succeeded) {
            return {
                success: true,
                deduplicated: true,
                providerConfigured: prev.providerConfigured,
                provider: prev.provider,
                deliveryMethod: 'whatsapp_business_api',
                whatsappStatus: prev.whatsappStatus || 'Sent',
                deliveryConfirmed: prev.whatsappStatus === 'Delivered',
                recipient: displayRecipient,
                messageId: prev.messageId || '',
                apiStatusCode: prev.apiStatusCode || 200,
                apiResponseSummary: prev.apiResponseSummary || 'Duplicate send prevented (already submitted)',
                timestamp: prev.timestamp || timestamp,
                attemptCount: prev.attemptCount || 1,
                templateName: templateName || 'Custom',
                waMeUrl: fallbackWaMeUrl,
                messagePreview: message,
            };
        }
    }

    // Custom test transport (for deterministic unit tests covering Sent, Failed, Retry, Dedup)
    if (_customProviderTransportForTesting) {
        let attempts = 0;
        let lastErr = null;
        let lastStatusCode = null;
        while (attempts <= maxRetries) {
            attempts++;
            try {
                const res = await _customProviderTransportForTesting({
                    to: formattedPhone,
                    recipient: displayRecipient,
                    message,
                    templateName,
                    approvedTemplateName,
                    templateParameters,
                    dedupKey,
                    attempt: attempts,
                });
                if (res && res.success) {
                    // Never elevate 'Sent' to 'Delivered' unless provider explicitly reports confirmed delivery
                    const status = res.whatsappStatus === 'Delivered' ? 'Delivered' : 'Sent';
                    const msgId = String(res.messageId || '').trim();
                    const result = {
                        success: true,
                        providerConfigured: true,
                        provider: res.provider || 'meta_cloud_api',
                        deliveryMethod: 'whatsapp_business_api',
                        whatsappStatus: status,
                        deliveryConfirmed: status === 'Delivered',
                        recipient: displayRecipient,
                        messageId: msgId,
                        apiStatusCode: Number(res.apiStatusCode || 200),
                        apiResponseSummary: String(res.apiResponseSummary || `Accepted by ${res.provider || 'meta_cloud_api'}${msgId ? ` (${msgId})` : ''}`),
                        timestamp: new Date().toISOString(),
                        attemptCount: attempts,
                        templateName: approvedTemplateName || templateName || 'Custom',
                        waMeUrl: fallbackWaMeUrl,
                        messagePreview: message,
                    };
                    if (effectiveDedup) {
                        _recentDispatches.set(effectiveDedup, { ...result, ts: Date.now(), succeeded: true });
                    }
                    return result;
                }
                lastErr = res?.error || 'WhatsApp provider rejected request';
                lastStatusCode = res?.apiStatusCode || 400;
                if (!res?.retryable) break;
            } catch (err) {
                lastErr = err.message || 'WhatsApp provider error';
                lastStatusCode = 502;
            }
            if (attempts <= maxRetries) {
                await sleep(10);
            }
        }
        return {
            success: false,
            providerConfigured: true,
            provider: 'meta_cloud_api',
            deliveryMethod: 'whatsapp_business_api',
            whatsappStatus: 'Failed',
            deliveryConfirmed: false,
            recipient: displayRecipient,
            messageId: '',
            apiStatusCode: lastStatusCode || 502,
            apiResponseSummary: String(lastErr || 'WhatsApp delivery failed'),
            timestamp: new Date().toISOString(),
            attemptCount: attempts,
            templateName: approvedTemplateName || templateName || 'Custom',
            error: String(lastErr || 'WhatsApp delivery failed'),
            failureReason: String(lastErr || 'WhatsApp delivery failed'),
            waMeUrl: fallbackWaMeUrl,
            messagePreview: message,
        };
    }

    // 0. On-Screen OTP Testing Mode (NODE_ENV !== 'production' && OTP_DELIVERY_MODE === 'on_screen'):
    // Hard-block external Twilio and Meta WhatsApp API dispatches unless explicitly enabled via WHATSAPP_ALLOW_LIVE_IN_STAGING=true.
    const liveAllowedInStaging = allowInTestMode || isLiveWhatsAppAllowedInTesting();
    if (isOnScreenOtpTestMode() && !liveAllowedInStaging) {
        const configured = isWhatsAppProviderConfigured();
        const reason = configured
            ? 'External WhatsApp dispatch is paused because staging on-screen testing mode is active. Set WHATSAPP_ALLOW_LIVE_IN_STAGING=true (with WHATSAPP_TEST_ALLOWLIST) to test live delivery.'
            : 'WhatsApp Business Cloud API credentials are not configured on the server.';
        console.info(`🧪 [On-Screen OTP Test Mode] External WhatsApp dispatch blocked for ${displayRecipient} (${templateName || 'Custom'}).`);
        return {
            success: false,
            providerConfigured: configured,
            provider: getActiveProviderName(),
            deliveryMethod: 'whatsapp_business_api',
            blockedInTestMode: true,
            whatsappStatus: configured ? 'BlockedInTestingMode' : 'NotConfigured',
            deliveryConfirmed: false,
            recipient: displayRecipient,
            messageId: '',
            apiStatusCode: null,
            apiResponseSummary: reason,
            timestamp,
            attemptCount: 0,
            templateName: templateName || 'Custom',
            error: reason,
            failureReason: reason,
            waMeUrl: fallbackWaMeUrl,
            messagePreview: message,
        };
    }

    // 0b. Staging Test Allowlist Safety Guard: when WHATSAPP_TEST_ALLOWLIST is configured in non-production,
    // only allow live external sends to explicitly authorized test numbers.
    if (String(process.env.NODE_ENV || '').toLowerCase() !== 'production') {
        const allowlist = getStagingWhatsAppAllowlist();
        if (allowlist.length > 0 && !allowlist.includes(formattedPhone)) {
            const reason = `Recipient ${displayRecipient} is not in WHATSAPP_TEST_ALLOWLIST for staging live testing.`;
            console.warn(`🛡️ [Staging Allowlist] ${reason}`);
            return {
                success: false,
                providerConfigured: isWhatsAppProviderConfigured(),
                provider: getActiveProviderName(),
                deliveryMethod: 'whatsapp_business_api',
                blockedByAllowlist: true,
                whatsappStatus: 'BlockedByTestAllowlist',
                deliveryConfirmed: false,
                recipient: displayRecipient,
                messageId: '',
                apiStatusCode: 403,
                apiResponseSummary: reason,
                timestamp,
                attemptCount: 0,
                templateName: templateName || 'Custom',
                error: reason,
                failureReason: reason,
                waMeUrl: fallbackWaMeUrl,
                messagePreview: message,
            };
        }
    }

    // 1. Meta WhatsApp Business Cloud API (Preferred when configured)
    const metaToken = String(process.env.WHATSAPP_API_TOKEN || '').trim();
    const metaPhoneNumberId = String(process.env.WHATSAPP_PHONE_NUMBER_ID || '').trim();
    const metaTemplateLang = String(process.env.WHATSAPP_TEMPLATE_LANGUAGE || 'en').trim();
    const configuredLogoUrl = String(process.env.WHATSAPP_LOGO_IMAGE_URL || '').trim();
    const hasPublicLogoImageUrl = /^https:\/\/.+/i.test(configuredLogoUrl);

    if (metaToken && metaPhoneNumberId) {
        const useApprovedTemplate = Boolean(approvedTemplateName && String(approvedTemplateName).trim());
        const bodyObj = useApprovedTemplate
            ? {
                messaging_product: 'whatsapp',
                to: formattedPhone,
                type: 'template',
                template: {
                    name: String(approvedTemplateName).trim(),
                    language: { code: metaTemplateLang },
                    ...(Array.isArray(templateParameters) && templateParameters.length > 0
                        ? {
                            components: [
                                ...(hasPublicLogoImageUrl
                                    ? [{
                                        type: 'header',
                                        parameters: [{ type: 'image', image: { link: configuredLogoUrl } }],
                                    }]
                                    : []),
                                {
                                    type: 'body',
                                    parameters: templateParameters.map((val) => ({
                                        type: 'text',
                                        text: String(val ?? '').slice(0, 512),
                                    })),
                                },
                            ],
                        }
                        : {}),
                },
            }
            : (hasPublicLogoImageUrl
                ? {
                    messaging_product: 'whatsapp',
                    to: formattedPhone,
                    type: 'image',
                    image: { link: configuredLogoUrl, caption: message },
                }
                : {
                    messaging_product: 'whatsapp',
                    to: formattedPhone,
                    type: 'text',
                    text: { preview_url: true, body: message },
                });

        const payloadString = JSON.stringify(bodyObj);
        let attempts = 0;
        let lastError = '';
        let lastStatusCode = null;

        while (attempts <= maxRetries) {
            attempts++;
            try {
                const metaRes = await _postMetaGraphJson(metaPhoneNumberId, metaToken, payloadString);
                lastStatusCode = metaRes.statusCode;
                let parsedBody = {};
                try { parsedBody = JSON.parse(metaRes.body || '{}'); } catch (_) { }

                if (metaRes.statusCode >= 200 && metaRes.statusCode < 300) {
                    const msgId = String(parsedBody?.messages?.[0]?.id || '').trim();
                    const msgStatus = String(parsedBody?.messages?.[0]?.message_status || 'accepted').trim();
                    console.log(`✅ WhatsApp accepted by Meta Cloud API for ${displayRecipient} (id=${msgId || 'n/a'})`);
                    // Provider accepted message -> status is 'Sent' (NOT 'Delivered' until webhook confirms delivery)
                    const result = {
                        success: true,
                        providerConfigured: true,
                        provider: 'meta_cloud_api',
                        deliveryMethod: 'whatsapp_business_api',
                        whatsappStatus: 'Sent',
                        deliveryConfirmed: false,
                        recipient: displayRecipient,
                        messageId: msgId,
                        apiStatusCode: metaRes.statusCode,
                        apiResponseSummary: `Meta Cloud API HTTP ${metaRes.statusCode} (${msgStatus}${msgId ? `, id=${msgId}` : ''})`,
                        timestamp: new Date().toISOString(),
                        attemptCount: attempts,
                        templateName: useApprovedTemplate ? String(approvedTemplateName).trim() : (templateName || 'text'),
                        waMeUrl: fallbackWaMeUrl,
                        messagePreview: message,
                    };
                    if (effectiveDedup) {
                        _recentDispatches.set(effectiveDedup, { ...result, ts: Date.now(), succeeded: true });
                    }
                    return result;
                }

                const metaErrCode = parsedBody?.error?.code ? ` [code ${parsedBody.error.code}]` : '';
                const metaErrDetail = parsedBody?.error?.error_data?.details ? ` — ${parsedBody.error.error_data.details}` : '';
                lastError = `${parsedBody?.error?.message || `Meta API HTTP ${metaRes.statusCode}`}${metaErrCode}${metaErrDetail}`;
                const retryable = metaRes.statusCode >= 500 || metaRes.statusCode === 429;
                if (!retryable) break;
            } catch (err) {
                lastError = err.message || 'Meta WhatsApp request failed';
                lastStatusCode = 502;
            }
            if (attempts <= maxRetries) {
                await sleep(300 * attempts);
            }
        }

        console.error(`❌ Meta WhatsApp send failed after ${attempts} attempt(s): ${lastError}`);
        return {
            success: false,
            providerConfigured: true,
            provider: 'meta_cloud_api',
            deliveryMethod: 'whatsapp_business_api',
            whatsappStatus: 'Failed',
            deliveryConfirmed: false,
            recipient: displayRecipient,
            messageId: '',
            apiStatusCode: lastStatusCode || 502,
            apiResponseSummary: `Meta Cloud API HTTP ${lastStatusCode || 'ERR'}: ${lastError}`,
            timestamp: new Date().toISOString(),
            attemptCount: attempts,
            templateName: useApprovedTemplate ? String(approvedTemplateName).trim() : (templateName || 'Custom'),
            error: lastError,
            failureReason: lastError,
            waMeUrl: fallbackWaMeUrl,
            messagePreview: message,
        };
    }

    // 2. Twilio WhatsApp Integration if configured
    const twilioAccountSid = String(process.env.TWILIO_ACCOUNT_SID || '').trim();
    const twilioAuthToken = String(process.env.TWILIO_AUTH_TOKEN || '').trim();
    const twilioFromNumber = process.env.TWILIO_WHATSAPP_FROM || 'whatsapp:+14155238886';

    if (twilioAccountSid && twilioAuthToken) {
        let attempts = 0;
        let lastError = '';
        let lastStatusCode = null;
        while (attempts <= maxRetries) {
            attempts++;
            try {
                const basicAuth = Buffer.from(`${twilioAccountSid}:${twilioAuthToken}`).toString('base64');
                const twResp = await fetch(`https://api.twilio.com/2010-04-01/Accounts/${encodeURIComponent(twilioAccountSid)}/Messages.json`, {
                    method: 'POST',
                    headers: {
                        Authorization: `Basic ${basicAuth}`,
                        'Content-Type': 'application/x-www-form-urlencoded',
                    },
                    body: new URLSearchParams({
                        From: twilioFromNumber.startsWith('whatsapp:') ? twilioFromNumber : `whatsapp:${twilioFromNumber}`,
                        To: `whatsapp:+${formattedPhone}`,
                        Body: message,
                    }),
                    signal: AbortSignal.timeout(15000),
                });
                const res = await twResp.json().catch(() => ({}));
                if (!twResp.ok || !res.sid) {
                    throw new Error(res.message || `Twilio WhatsApp HTTP ${twResp.status}`);
                }
                const status = String(res.status || '').toLowerCase() === 'delivered' ? 'Delivered' : 'Sent';
                console.log(`✅ WhatsApp accepted by Twilio SID: ${res.sid} (status=${status})`);
                const result = {
                    success: true,
                    providerConfigured: true,
                    provider: 'twilio_whatsapp',
                    deliveryMethod: 'whatsapp_business_api',
                    whatsappStatus: status,
                    deliveryConfirmed: status === 'Delivered',
                    recipient: displayRecipient,
                    messageId: String(res.sid || '').trim(),
                    apiStatusCode: 201,
                    apiResponseSummary: `Twilio WhatsApp accepted (status=${res.status || 'queued'}, sid=${res.sid || ''})`,
                    timestamp: new Date().toISOString(),
                    attemptCount: attempts,
                    templateName: templateName || 'Custom',
                    waMeUrl: fallbackWaMeUrl,
                    messagePreview: message,
                };
                if (effectiveDedup) {
                    _recentDispatches.set(effectiveDedup, { ...result, ts: Date.now(), succeeded: true });
                }
                return result;
            } catch (err) {
                lastError = err.message || 'Twilio WhatsApp error';
                lastStatusCode = Number(err.status || 502);
                if (lastStatusCode && lastStatusCode < 500 && lastStatusCode !== 429) break;
            }
            if (attempts <= maxRetries) {
                await sleep(300 * attempts);
            }
        }
        console.error(`❌ Twilio WhatsApp send failed after ${attempts} attempt(s): ${lastError}`);
        return {
            success: false,
            providerConfigured: true,
            provider: 'twilio_whatsapp',
            deliveryMethod: 'whatsapp_business_api',
            whatsappStatus: 'Failed',
            deliveryConfirmed: false,
            recipient: displayRecipient,
            messageId: '',
            apiStatusCode: lastStatusCode || 502,
            apiResponseSummary: `Twilio WhatsApp error: ${lastError}`,
            timestamp: new Date().toISOString(),
            attemptCount: attempts,
            templateName: templateName || 'Custom',
            error: lastError,
            failureReason: lastError,
            waMeUrl: fallbackWaMeUrl,
            messagePreview: message,
        };
    }

    // 3. External WhatsApp provider is not configured — never simulate or fake delivery
    console.info(`ℹ️ External WhatsApp provider not configured (skipped send to ${displayRecipient} for ${templateName || 'Custom'}).`);
    return {
        success: false,
        providerConfigured: false,
        provider: 'none',
        deliveryMethod: 'whatsapp_business_api',
        whatsappStatus: 'NotConfigured',
        deliveryConfirmed: false,
        recipient: displayRecipient,
        messageId: '',
        apiStatusCode: null,
        apiResponseSummary: 'WhatsApp Business Cloud API credentials are not configured on the server.',
        timestamp,
        attemptCount: 0,
        templateName: templateName || 'Custom',
        error: 'WhatsApp Business Cloud API credentials are not configured on the server.',
        failureReason: 'WhatsApp Business Cloud API credentials are not configured on the server.',
        waMeUrl: fallbackWaMeUrl,
        messagePreview: message,
    };
};

/**
 * 1. Send New Referral WhatsApp Notification to REFERRED PATIENT
 */
const sendNewReferralWhatsApp = async ({
    referralDbId,
    referralId,
    referredPatientName,
    referredPatientMobile,
    doctorName,
    doctorSpecialty,
    doctorClinic,
    clinicName,
    clinicAddress,
    doctorAddress,
    doctorCity,
    doctorDistrict,
    doctorState,
    doctorPincode,
    clinicContactNumber,
    doctorPhone,
    clinicLatitude,
    clinicLongitude,
    clinicPlaceId,
    clinicMapsUrl,
    referrerName,
    referralReason,
    clinicalComplaint,
    preferredDate,
    preferredTime,
    consultationMode,
    referralStatus = 'Pending',
    consentGranted = true,
}) => {
    if (consentGranted === false) {
        const res = {
            success: false,
            providerConfigured: isWhatsAppProviderConfigured(),
            provider: getActiveProviderName(),
            whatsappStatus: 'ConsentNotGranted',
            deliveryConfirmed: false,
            recipient: formatPhoneNumber(referredPatientMobile) ? `+${formatPhoneNumber(referredPatientMobile)}` : '',
            messageId: '',
            timestamp: new Date().toISOString(),
            attemptCount: 0,
            error: 'WhatsApp notification skipped because recipient consent was not granted.',
        };
        if (referralDbId) await recordWhatsAppDeliveryLog(referralDbId, res, 'patient');
        return res;
    }

    const effectiveClinicName = String(clinicName || doctorClinic || '').trim();
    const rawAddressParts = [
        String(clinicAddress || doctorAddress || '').trim(),
        String(doctorCity || '').trim(),
        String(doctorDistrict || '').trim(),
        String(doctorState || '').trim(),
        String(doctorPincode || '').trim(),
    ].filter(Boolean);
    const dedupAddressParts = [];
    for (const part of rawAddressParts) {
        const lower = part.toLowerCase();
        if (!dedupAddressParts.some((p) => p.toLowerCase().includes(lower))) {
            dedupAddressParts.push(part);
        }
    }
    const effectiveClinicAddress = dedupAddressParts.join(', ');
    const effectiveContact = String(clinicContactNumber || doctorPhone || '').trim();
    const effectiveMapsUrl = String(clinicMapsUrl || '').trim() || buildClinicGoogleMapsUrl({
        latitude: clinicLatitude,
        longitude: clinicLongitude,
        placeId: clinicPlaceId,
        clinicName: effectiveClinicName,
    });
    const effectiveRefId = String(referralId || referralDbId || 'REF-PENDING').trim();
    const effectiveReason = sanitizePublicReferralReason(referralReason || clinicalComplaint);

    const message = buildNewReferralWhatsAppMessage({
        referredPatientName,
        referralId: effectiveRefId,
        referrerName,
        doctorName,
        doctorSpecialty,
        clinicName: effectiveClinicName,
        clinicAddress: effectiveClinicAddress,
        clinicContactNumber: effectiveContact,
        referralReason: effectiveReason,
        clinicMapsUrl: effectiveMapsUrl,
        preferredDate,
        preferredTime,
        consultationMode,
        referralStatus,
    });

    const approvedTemplateName = String(process.env.WHATSAPP_REFERRAL_TEMPLATE_NAME || '').trim();
    const result = await dispatchWhatsApp({
        to: referredPatientMobile,
        message,
        templateName: 'NEW_REFERRAL_PATIENT',
        approvedTemplateName: approvedTemplateName || undefined,
        templateParameters: approvedTemplateName
            ? [
                String(referredPatientName || 'Patient').trim(),
                effectiveRefId,
                String(referrerName || 'GS Health').trim(),
                normalizeDoctorDisplayName(doctorName),
                String(doctorSpecialty || 'Specialist Consultation').trim(),
                effectiveClinicName || 'Independent Practice',
                effectiveClinicAddress || 'Clinic Address Not Available',
                effectiveContact || 'Not Available',
                effectiveReason,
                effectiveMapsUrl || 'Not Available',
            ]
            : undefined,
        dedupKey: effectiveRefId,
    });

    if (referralDbId) {
        await recordWhatsAppDeliveryLog(referralDbId, result, 'patient');
    }

    return result;
};

/**
 * Builds the exact GS Health WhatsApp message after a doctor accepts a patient referral
 * and confirms the appointment slot.
 */
const buildReferralAcceptedWhatsAppMessage = ({
    referredPatientName,
    doctorName,
    clinicName,
    clinicAddress,
    clinicContactNumber,
    clinicPhone,
    confirmedDate,
    confirmedTimeSlot,
    consultationMode,
    appointmentReference,
    clinicMapsUrl,
}) => {
    const patientLabel = String(referredPatientName || 'Patient').trim() || 'Patient';
    const doctorLabel = normalizeDoctorDisplayName(doctorName);
    const clinicLabel = String(clinicName || '').trim() || 'GS Health Partner Clinic';
    const contactLabel = String(clinicContactNumber || clinicPhone || '').trim();
    const addressLabel = String(clinicAddress || '').trim() || 'Address available in GS Health App';
    const dateLabel = String(confirmedDate || '').trim() || 'To be confirmed';
    const timeLabel = String(confirmedTimeSlot || '').trim() || 'To be confirmed';
    const modeLabel = String(consultationMode || '').trim() || 'In-Person';
    const refLabel = String(appointmentReference || '').trim() || 'Confirmed in GS Health';
    const mapsLabel = String(clinicMapsUrl || '').trim();

    const lines = [
        `Hello ${patientLabel},`,
        '',
        `Your referral request has been accepted by ${doctorLabel}.`,
        '',
        'Your appointment has been confirmed.',
        '',
        `Clinic: ${clinicLabel}`,
        ...(contactLabel ? [`Clinic Contact: ${contactLabel}`] : []),
        `Address: ${addressLabel}`,
        `Date: ${dateLabel}`,
        `Time: ${timeLabel}`,
        `Consultation: ${modeLabel}`,
        '',
        `Appointment Reference: ${refLabel}`,
    ];

    if (mapsLabel) {
        lines.push(`Clinic Location: ${mapsLabel}`);
    }

    lines.push('');
    lines.push('Thank you for choosing GS Health.');

    return lines.join('\n');
};

const hasAcceptedWhatsAppAlreadyBeenDispatched = async (referralDbId) => {
    if (!referralDbId) return null;
    const cleanId = String(referralDbId).trim();
    const log = await getLatestWhatsAppDeliveryLog(cleanId);
    if (!log) return null;
    const isAcceptedMsg =
        String(log.messageType || '').toLowerCase() === 'accepted_confirmation' ||
        String(log.templateName || '').toUpperCase().includes('ACCEPTED');
    const st = String(log.whatsappStatus || '').toLowerCase();
    if (isAcceptedMsg && (st === 'sent' || st === 'delivered')) {
        return log;
    }
    return null;
};

/**
 * 2. Send Referral Accepted WhatsApp Notification to REFERRED PATIENT
 */
const sendReferralAcceptedWhatsApp = async ({
    referralDbId,
    referredPatientName,
    referredPatientMobile,
    doctorName,
    doctorSpecialty,
    doctorClinic,
    clinicName,
    clinicAddress,
    clinicContactNumber,
    clinicPhone,
    clinicMapsUrl,
    confirmedDate,
    confirmedTimeSlot,
    consultationMode,
    appointmentId,
    referralId,
    acceptedByDoctorName,
    customMessage,
    consentGranted = true,
}) => {
    if (consentGranted === false) {
        const skippedRes = {
            success: false,
            providerConfigured: isWhatsAppProviderConfigured(),
            provider: getActiveProviderName(),
            whatsappStatus: 'ConsentNotGranted',
            deliveryConfirmed: false,
            recipient: formatPhoneNumber(referredPatientMobile) ? `+${formatPhoneNumber(referredPatientMobile)}` : '',
            messageId: '',
            messageType: 'accepted_confirmation',
            acceptedByDoctorName: acceptedByDoctorName || normalizeDoctorDisplayName(doctorName),
            appointmentId: String(appointmentId || '').trim(),
            timestamp: new Date().toISOString(),
            attemptCount: 0,
            error: 'WhatsApp notification skipped because patient consent was not granted.',
        };
        if (referralDbId) {
            await recordWhatsAppDeliveryLog(referralDbId, skippedRes, 'patient');
        }
        return skippedRes;
    }

    const effectiveClinic = String(clinicName || doctorClinic || '').trim() || 'GS Health Partner Clinic';
    const effectiveAddress = String(clinicAddress || '').trim() || 'Address available in GS Health App';
    const effectiveClinicContact = String(clinicContactNumber || clinicPhone || '').trim();
    const effectiveDate = String(confirmedDate || '').trim() || 'Scheduled';
    const effectiveTime = String(confirmedTimeSlot || '').trim() || 'Scheduled';
    const effectiveMode = String(consultationMode || '').trim() || 'In-Person';
    const effectiveRef = String(appointmentId || referralId || '').trim() || 'Confirmed in GS Health';
    const effectiveMaps = String(clinicMapsUrl || '').trim();

    const defaultMessage = buildReferralAcceptedWhatsAppMessage({
        referredPatientName,
        doctorName,
        clinicName: effectiveClinic,
        clinicAddress: effectiveAddress,
        clinicContactNumber: effectiveClinicContact,
        confirmedDate: effectiveDate,
        confirmedTimeSlot: effectiveTime,
        consultationMode: effectiveMode,
        appointmentReference: effectiveRef,
        clinicMapsUrl: effectiveMaps,
    });
    const cleanCustom = String(customMessage || '').trim();
    const message = cleanCustom.length >= 20 ? cleanCustom : defaultMessage;

    const approvedTemplateName = String(process.env.WHATSAPP_REFERRAL_ACCEPTED_TEMPLATE_NAME || '').trim();
    const result = await dispatchWhatsApp({
        to: referredPatientMobile,
        message,
        templateName: 'REFERRAL_ACCEPTED_PATIENT',
        approvedTemplateName: approvedTemplateName || undefined,
        templateParameters: approvedTemplateName
            ? [
                String(referredPatientName || 'Patient').trim(),
                normalizeDoctorDisplayName(doctorName),
                effectiveClinic,
                effectiveAddress,
                effectiveDate,
                effectiveTime,
                effectiveMode,
                effectiveRef,
                effectiveMaps || 'Not Available',
            ]
            : undefined,
        dedupKey: `${referralId || referralDbId || normalizeDoctorDisplayName(doctorName)}|accepted_confirmation`,
    });

    const enrichedResult = {
        ...result,
        messageType: 'accepted_confirmation',
        acceptedByDoctorName: acceptedByDoctorName || normalizeDoctorDisplayName(doctorName),
        appointmentId: String(appointmentId || '').trim(),
    };
    if (referralDbId) {
        await recordWhatsAppDeliveryLog(referralDbId, enrichedResult, 'patient');
    }
    return enrichedResult;
};

/**
 * 3. Send Referral Rejected WhatsApp Notification to REFERRED PATIENT
 */
const sendReferralRejectedWhatsApp = async ({
    referralDbId,
    referredPatientName,
    referredPatientMobile,
    doctorName,
    rejectionReason,
    referralId,
}) => {
    const formattedDoctor = normalizeDoctorDisplayName(doctorName);
    const reasonText = rejectionReason && rejectionReason.trim().length > 0 ? `\n\nNote: ${rejectionReason.trim()}` : '';
    const refLine = referralId ? `\nReferral ID: ${referralId}` : '';

    const message = `Hello ${referredPatientName || 'Patient'},\n\nYour referral to ${formattedDoctor} could not be accepted at this time.${refLine}${reasonText}\n\nStatus: Rejected\n\nPlease contact GS Health or select another available doctor if required.\n\nThank you,\nGS Health Team`;

    const result = await dispatchWhatsApp({
        to: referredPatientMobile,
        message,
        templateName: 'REFERRAL_REJECTED_PATIENT',
        approvedTemplateName: String(process.env.WHATSAPP_REFERRAL_REJECTED_TEMPLATE_NAME || '').trim() || undefined,
        dedupKey: `${referralId || formattedDoctor}|rejected`,
    });
    if (referralDbId) {
        await recordWhatsAppDeliveryLog(referralDbId, result, 'patient');
    }
    return result;
};

const sendDoctorBookingAlert = async ({
    doctorPhone,
    doctorName,
    clinicName,
    clinicPhone,
    patientName,
    appointmentDate,
    appointmentTime,
    appointmentType,
    bookingId,
}) => {
    const clinicPart = clinicName ? ` Clinic: ${clinicName}.` : '';
    const clinicPhonePart = clinicPhone ? ` Clinic Contact: ${clinicPhone}.` : '';
    const message = `GS HEALTH: New appointment booking (${appointmentType || 'Consultation'}) for ${doctorName || 'Doctor'}.${clinicPart}${clinicPhonePart} Patient: ${patientName || 'Patient'}, Date: ${appointmentDate}, Time: ${appointmentTime}.`;
    return await dispatchWhatsApp({
        to: doctorPhone,
        message,
        templateName: 'DOCTOR_NEW_BOOKING',
        dedupKey: bookingId || `${appointmentDate}|${appointmentTime}`,
    });
};

const sendClinicBookingAlert = async ({
    clinicPhone,
    clinicName,
    doctorName,
    patientName,
    appointmentDate,
    appointmentTime,
    bookingId,
}) => {
    const clinicPhonePart = clinicPhone ? ` Clinic Contact: ${clinicPhone}.` : '';
    const message = `GS HEALTH (${clinicName || 'Clinic'}): New appointment booking with ${doctorName || 'Doctor'}.${clinicPhonePart} Patient: ${patientName || 'Patient'}, Date: ${appointmentDate}, Time: ${appointmentTime}.`;
    return await dispatchWhatsApp({
        to: clinicPhone,
        message,
        templateName: 'CLINIC_NEW_BOOKING',
        dedupKey: bookingId || `${appointmentDate}|${appointmentTime}`,
    });
};

const _appointmentConfirmedAudit = new Map();

/**
 * Builds a clean GS Health Appointment Confirmation WhatsApp message for the patient.
 * Includes patient name, doctor name, clinic name (if applicable), date, time, and Confirmed status.
 */
const buildAppointmentConfirmedWhatsAppMessage = ({
    patientName,
    doctorName,
    clinicName,
    appointmentDate,
    appointmentTime,
    consultationMode,
}) => {
    const patLabel = String(patientName || 'Patient').trim() || 'Patient';
    const docLabel = normalizeDoctorDisplayName(doctorName);
    const clinicLabel = String(clinicName || '').trim();
    const dateLabel = String(appointmentDate || 'Scheduled').trim() || 'Scheduled';
    const timeLabel = String(appointmentTime || 'Scheduled').trim() || 'Scheduled';
    const modeLabel = String(consultationMode || '').trim();

    const lines = [
        `Hello ${patLabel},`,
        '',
        'Your appointment with GS Health has been confirmed.',
        '',
        'Appointment Details:',
        `Patient Name: ${patLabel}`,
        `Doctor Name: ${docLabel}`,
        ...(clinicLabel ? [`Clinic Name: ${clinicLabel}`] : []),
        `Appointment Date: ${dateLabel}`,
        `Appointment Time: ${timeLabel}`,
        ...(modeLabel ? [`Consultation Mode: ${modeLabel}`] : []),
        'Appointment Status: Confirmed',
        '',
        'Please arrive 10 minutes early for in-person visits or keep your phone ready for online consultations.',
        '',
        'Thank you,',
        'GS Health Team',
    ];
    return lines.join('\n');
};

/**
 * Checks whether an appointment-confirmed WhatsApp notification was already successfully
 * dispatched (in-memory + existing `notifications` table) to prevent duplicates.
 */
const hasAppointmentConfirmedWhatsAppAlreadyBeenDispatched = async (appointmentId) => {
    const cleanId = String(appointmentId || '').trim();
    if (!cleanId) return false;
    const cached = _appointmentConfirmedAudit.get(cleanId);
    if (cached && (cached.whatsappStatus === 'Sent' || cached.whatsappStatus === 'Delivered')) {
        return true;
    }
    try {
        const { supabaseAdmin } = require('../config/supabase');
        const { data, error } = await supabaseAdmin
            .from('notifications')
            .select('message')
            .eq('recipient_role', 'SystemAudit')
            .eq('recipient_id', cleanId)
            .eq('type', 'WHATSAPP_APPT_CONFIRMED_LOG')
            .order('created_at', { ascending: false })
            .limit(5);
        if (!error && Array.isArray(data)) {
            for (const row of data) {
                if (!row?.message) continue;
                try {
                    const parsed = JSON.parse(row.message);
                    const st = String(parsed?.whatsappStatus || '').toLowerCase();
                    if (st === 'sent' || st === 'delivered') {
                        _appointmentConfirmedAudit.set(cleanId, parsed);
                        return true;
                    }
                } catch (_) { }
            }
        }
    } catch (_) { }
    return false;
};

/**
 * Persists appointment WhatsApp confirmation delivery metadata in the existing `notifications`
 * table (zero schema changes needed).
 */
const recordAppointmentWhatsAppLog = async (appointmentId, auditEntry) => {
    const cleanId = String(appointmentId || '').trim();
    if (!cleanId || !auditEntry) return;
    const record = {
        appointmentId: cleanId,
        recipient: String(auditEntry.recipient || '').trim(),
        whatsappStatus: String(auditEntry.whatsappStatus || 'NotConfigured').trim(),
        providerConfigured: Boolean(auditEntry.providerConfigured),
        provider: String(auditEntry.provider || 'none').trim(),
        messageId: String(auditEntry.messageId || '').trim(),
        deliveryConfirmed: auditEntry.whatsappStatus === 'Delivered',
        timestamp: auditEntry.timestamp || new Date().toISOString(),
        error: auditEntry.error ? String(auditEntry.error) : null,
        failureReason: auditEntry.failureReason ? String(auditEntry.failureReason) : null,
    };
    _appointmentConfirmedAudit.set(cleanId, record);
    try {
        const { Notification } = require('../models/Schemas');
        await Notification.create({
            recipient_role: 'SystemAudit',
            recipient_id: cleanId,
            type: 'WHATSAPP_APPT_CONFIRMED_LOG',
            title: `Appointment WhatsApp ${record.whatsappStatus}`,
            message: JSON.stringify(record),
        });
    } catch (_) { }
};

/**
 * Dispatches an Appointment Confirmed WhatsApp message to the patient's registered mobile number.
 * - Uses the existing Meta Cloud API / Twilio WhatsApp provider via `dispatchWhatsApp`.
 * - Strictly deduplicates per appointmentId (never sends twice on repeated accept).
 * - Never simulates success when unconfigured; returns missing env var names (no secrets).
 */
const sendAppointmentConfirmedWhatsApp = async ({
    appointmentId,
    patientPhone,
    patientName,
    doctorName,
    clinicName,
    appointmentDate,
    appointmentTime,
    consultationMode,
}) => {
    const cleanId = String(appointmentId || '').trim();
    const message = buildAppointmentConfirmedWhatsAppMessage({
        patientName,
        doctorName,
        clinicName,
        appointmentDate,
        appointmentTime,
        consultationMode,
    });
    const configHealth = getWhatsAppConfigHealth();

    if (cleanId && await hasAppointmentConfirmedWhatsAppAlreadyBeenDispatched(cleanId)) {
        const prev = _appointmentConfirmedAudit.get(cleanId) || {};
        return {
            success: true,
            duplicateSkipped: true,
            providerConfigured: configHealth.configured,
            provider: prev.provider || configHealth.provider,
            whatsappStatus: 'AlreadySent',
            deliveryConfirmed: prev.whatsappStatus === 'Delivered',
            recipient: prev.recipient || '',
            messageId: prev.messageId || '',
            messagePreview: message,
            waMeUrl: buildWhatsAppManualShareUrl(patientPhone, message),
            note: 'WhatsApp confirmation was already sent for this appointment.',
        };
    }

    const result = await dispatchWhatsApp({
        to: patientPhone,
        message,
        templateName: 'APPOINTMENT_CONFIRMED_PATIENT',
        approvedTemplateName: String(process.env.WHATSAPP_APPOINTMENT_CONFIRMED_TEMPLATE_NAME || '').trim() || undefined,
        templateParameters: String(process.env.WHATSAPP_APPOINTMENT_CONFIRMED_TEMPLATE_NAME || '').trim()
            ? [
                String(patientName || 'Patient').trim(),
                normalizeDoctorDisplayName(doctorName),
                String(clinicName || 'GS Health Clinic').trim(),
                String(appointmentDate || 'Scheduled').trim(),
                String(appointmentTime || 'Scheduled').trim(),
                'Confirmed',
            ]
            : undefined,
        dedupKey: cleanId ? `${cleanId}|confirmed` : `${appointmentDate}|${appointmentTime}|confirmed`,
    });

    const enrichedResult = {
        ...result,
        missingEnvVars: configHealth.configured ? [] : configHealth.missingEnvVars,
        waMeUrl: result.waMeUrl || buildWhatsAppManualShareUrl(patientPhone, message),
        messagePreview: message,
    };

    if (cleanId) {
        await recordAppointmentWhatsAppLog(cleanId, enrichedResult);
    }
    return enrichedResult;
};

const sendDoctorReferralAlert = async ({
    referralDbId,
    doctorPhone,
    doctorName,
    patientName,
    referrerName,
    specialty,
    clinicName,
    clinicAddress,
    clinicContactNumber,
    preferredDate,
    preferredTime,
    consultationMode,
    referralDate,
    referralStatus = 'Pending',
    referralId,
}) => {
    const slotText = [String(preferredDate || '').trim(), String(preferredTime || '').trim()].filter(Boolean).join(' at ');
    const lines = [
        `GS HEALTH Referral Alert (${referralStatus})`,
        `Referral ID: ${referralId || 'REF-PENDING'}`,
        `Doctor: ${normalizeDoctorDisplayName(doctorName)} (${specialty || 'Specialist'})`,
        ...(clinicName ? [`Clinic: ${clinicName}`] : []),
        ...(clinicContactNumber ? [`Clinic Contact: ${clinicContactNumber}`] : []),
        ...(clinicAddress ? [`Clinic Address: ${clinicAddress}`] : []),
        `Referred Patient: ${patientName || 'Patient'}`,
        ...(referrerName ? [`Referred By: ${referrerName}`] : []),
        ...(slotText ? [`Preferred Slot: ${slotText}${consultationMode ? ` (${consultationMode})` : ''}`] : [`Date: ${referralDate || ''}`]),
        'Please open GS HEALTH Doctor Dashboard to accept or reject this referral request.',
    ];
    const message = lines.join('\n');
    const approvedTemplateName = String(process.env.WHATSAPP_DOCTOR_REFERRAL_TEMPLATE_NAME || '').trim();
    const result = await dispatchWhatsApp({
        to: doctorPhone,
        message,
        templateName: 'DOCTOR_NEW_REFERRAL',
        approvedTemplateName: approvedTemplateName || undefined,
        templateParameters: approvedTemplateName
            ? [
                String(referralId || 'REF-PENDING'),
                normalizeDoctorDisplayName(doctorName),
                String(patientName || 'Patient'),
                String(clinicName || 'GS Health Clinic'),
                slotText || String(referralDate || ''),
                String(referralStatus || 'Pending'),
            ]
            : undefined,
        dedupKey: `${referralId || ''}|doctor`,
    });
    if (referralDbId) {
        await recordWhatsAppDeliveryLog(referralDbId, result, 'doctor');
    }
    return result;
};

const sendClinicReferralAlert = async ({
    referralDbId,
    clinicPhone,
    clinicName,
    clinicAddress,
    clinicContactNumber,
    doctorName,
    specialty,
    patientName,
    referrerName,
    preferredDate,
    preferredTime,
    consultationMode,
    referralDate,
    referralStatus = 'Pending',
    referralId,
}) => {
    const slotText = [String(preferredDate || '').trim(), String(preferredTime || '').trim()].filter(Boolean).join(' at ');
    const effectiveClinicContact = String(clinicContactNumber || clinicPhone || '').trim();
    const lines = [
        `GS HEALTH Clinic Referral Alert (${referralStatus})`,
        `Referral ID: ${referralId || 'REF-PENDING'}`,
        `Clinic: ${clinicName || 'Clinic'}`,
        ...(effectiveClinicContact ? [`Clinic Contact: ${effectiveClinicContact}`] : []),
        ...(clinicAddress ? [`Clinic Address: ${clinicAddress}`] : []),
        `Receiving Doctor: ${normalizeDoctorDisplayName(doctorName)} (${specialty || 'Specialist'})`,
        `Referred Patient: ${patientName || 'Patient'}`,
        ...(referrerName ? [`Referred By: ${referrerName}`] : []),
        ...(slotText ? [`Preferred Slot: ${slotText}${consultationMode ? ` (${consultationMode})` : ''}`] : [`Date: ${referralDate || ''}`]),
        'Open GS HEALTH Clinic Dashboard to review and confirm.',
    ];
    const message = lines.join('\n');
    const approvedTemplateName = String(process.env.WHATSAPP_CLINIC_REFERRAL_TEMPLATE_NAME || '').trim();
    const result = await dispatchWhatsApp({
        to: clinicPhone,
        message,
        templateName: 'CLINIC_NEW_REFERRAL',
        approvedTemplateName: approvedTemplateName || undefined,
        templateParameters: approvedTemplateName
            ? [
                String(referralId || 'REF-PENDING'),
                String(clinicName || 'Clinic'),
                normalizeDoctorDisplayName(doctorName),
                String(patientName || 'Patient'),
                slotText || String(referralDate || ''),
                String(referralStatus || 'Pending'),
            ]
            : undefined,
        dedupKey: `${referralId || ''}|clinic`,
    });
    if (referralDbId) {
        await recordWhatsAppDeliveryLog(referralDbId, result, 'clinic');
    }
    return result;
};

const sendAdminReferralAlert = async ({
    referralDbId,
    adminPhone,
    referralId,
    referrerName,
    patientName,
    doctorName,
    clinicName,
    clinicAddress,
    clinicContactNumber,
    preferredDate,
    preferredTime,
    consultationMode,
    referralStatus = 'Pending',
}) => {
    const targetAdminPhone = String(adminPhone || process.env.ADMIN_WHATSAPP_NUMBER || process.env.ADMIN_WHATSAPP_PHONE || '').trim();
    const slotText = [String(preferredDate || '').trim(), String(preferredTime || '').trim()].filter(Boolean).join(' at ');
    const lines = [
        `GS HEALTH Admin Referral Alert (${referralStatus})`,
        `Referral ID: ${referralId || 'REF-PENDING'}`,
        `Referring Patient: ${referrerName || 'Patient'}`,
        `Referred Patient: ${patientName || 'Patient'}`,
        `Receiving Doctor: ${normalizeDoctorDisplayName(doctorName)}`,
        `Receiving Clinic: ${clinicName || 'Clinic'}`,
        ...(clinicContactNumber ? [`Clinic Contact: ${clinicContactNumber}`] : []),
        ...(clinicAddress ? [`Clinic Address: ${clinicAddress}`] : []),
        ...(slotText ? [`Preferred Slot: ${slotText}${consultationMode ? ` (${consultationMode})` : ''}`] : []),
        `Status: ${referralStatus}`,
    ];
    const message = lines.join('\n');
    const approvedTemplateName = String(process.env.WHATSAPP_ADMIN_REFERRAL_TEMPLATE_NAME || '').trim();
    const result = await dispatchWhatsApp({
        to: targetAdminPhone,
        message,
        templateName: 'ADMIN_NEW_REFERRAL',
        approvedTemplateName: approvedTemplateName || undefined,
        templateParameters: approvedTemplateName
            ? [
                String(referralId || 'REF-PENDING'),
                String(referrerName || 'Patient'),
                String(patientName || 'Patient'),
                normalizeDoctorDisplayName(doctorName),
                String(clinicName || 'Clinic'),
                slotText || 'Not specified',
                String(referralStatus || 'Pending'),
            ]
            : undefined,
        dedupKey: `${referralId || ''}|admin`,
    });
    if (referralDbId) {
        await recordWhatsAppDeliveryLog(referralDbId, result, 'admin');
    }
    return result;
};

/**
 * Processes asynchronous delivery status callbacks from Meta Cloud API or Twilio
 * so whatsappStatus transitions to 'Delivered' or 'Failed' ONLY on genuine provider confirmation.
 */
const processDeliveryStatusUpdate = async ({ messageId, rawStatus, errorText }) => {
    const cleanMsgId = String(messageId || '').trim();
    if (!cleanMsgId) return { updated: false };

    const lower = String(rawStatus || '').trim().toLowerCase();
    let mappedStatus = null;
    if (lower === 'delivered' || lower === 'read') mappedStatus = 'Delivered';
    else if (lower === 'sent' || lower === 'queued' || lower === 'accepted') mappedStatus = 'Sent';
    else if (lower === 'failed' || lower === 'undelivered') mappedStatus = 'Failed';
    if (!mappedStatus) return { updated: false };

    let matchedReferralId = null;
    let matchedRole = 'patient';
    let existingEntry = null;
    for (const [refId, entry] of _deliveryAuditByReferral.entries()) {
        if (entry?.messageId === cleanMsgId) {
            matchedReferralId = refId;
            matchedRole = entry.recipientType || 'patient';
            existingEntry = entry;
            break;
        }
    }
    if (!matchedReferralId) {
        for (const [refId, roleMap] of _recipientAuditByReferral.entries()) {
            for (const [rKey, entry] of Object.entries(roleMap || {})) {
                if (entry?.messageId === cleanMsgId) {
                    matchedReferralId = refId;
                    matchedRole = rKey;
                    existingEntry = entry;
                    break;
                }
            }
            if (matchedReferralId) break;
        }
    }

    if (matchedReferralId && existingEntry) {
        const updatedEntry = {
            ...existingEntry,
            recipientType: matchedRole,
            whatsappStatus: mappedStatus,
            deliveryConfirmed: mappedStatus === 'Delivered',
            apiResponseSummary: mappedStatus === 'Delivered'
                ? `Provider webhook confirmed ${lower} (id=${cleanMsgId})`
                : (mappedStatus === 'Failed'
                    ? `Provider webhook reported ${lower}: ${errorText || 'Delivery failed'}`
                    : (existingEntry.apiResponseSummary || `Webhook status: ${lower}`)),
            timestamp: new Date().toISOString(),
            ...(errorText ? { error: String(errorText), failureReason: String(errorText) } : {}),
        };
        await recordWhatsAppDeliveryLog(matchedReferralId, updatedEntry, matchedRole);
        if (matchedRole === 'patient') {
            try {
                const { Referral } = require('../models/Schemas');
                await Referral.findByIdAndUpdate(matchedReferralId, {
                    whatsapp_status: mappedStatus,
                });
            } catch (_) { }
        }
        return { updated: true, referralId: matchedReferralId, recipientType: matchedRole, whatsappStatus: mappedStatus };
    }
    return { updated: false };
};

/**
 * Records a manual WhatsApp chat fallback launch (`wa.me`) initiated by the doctor.
 * Strictly separated from WhatsApp Business API delivery — NEVER claims Sent or Delivered.
 */
const recordManualWhatsAppShareFallback = async ({
    referralDbId,
    referralId,
    referredPatientMobile,
    appointmentId,
    acceptedByDoctorName,
    messagePreview,
}) => {
    const phoneCheck = validateAndFormatWhatsAppPhone(referredPatientMobile);
    const waMeUrl = phoneCheck.valid ? buildWhatsAppManualShareUrl(phoneCheck.formatted, messagePreview) : '';
    const record = {
        success: phoneCheck.valid,
        manualFallback: true,
        providerConfigured: isWhatsAppProviderConfigured(),
        provider: 'manual_whatsapp_link',
        deliveryMethod: 'manual_whatsapp_link',
        whatsappStatus: phoneCheck.valid ? 'ManualShareOpened' : 'InvalidPhone',
        deliveryConfirmed: false,
        recipient: phoneCheck.e164,
        messageId: '',
        apiStatusCode: null,
        apiResponseSummary: phoneCheck.valid
            ? 'Doctor opened patient WhatsApp chat manually (not dispatched via WhatsApp Business API).'
            : phoneCheck.error,
        messageType: 'accepted_confirmation_manual',
        acceptedByDoctorName: String(acceptedByDoctorName || '').trim(),
        appointmentId: String(appointmentId || '').trim(),
        timestamp: new Date().toISOString(),
        attemptCount: 0,
        error: phoneCheck.valid ? null : phoneCheck.error,
        failureReason: phoneCheck.valid ? null : phoneCheck.error,
        waMeUrl,
        messagePreview: String(messagePreview || ''),
    };
    if (referralDbId) {
        await recordWhatsAppDeliveryLog(referralDbId, record, 'patient');
    }
    return record;
};

module.exports = {
    formatPhoneNumber,
    validateAndFormatWhatsAppPhone,
    buildWhatsAppManualShareUrl,
    isWhatsAppProviderConfigured,
    getActiveProviderName,
    getWhatsAppConfigHealth,
    buildClinicGoogleMapsUrl,
    buildNewReferralWhatsAppMessage,
    buildReferralAcceptedWhatsAppMessage,
    hasAcceptedWhatsAppAlreadyBeenDispatched,
    recordManualWhatsAppShareFallback,
    sanitizePublicReferralReason,
    recordWhatsAppDeliveryLog,
    getLatestWhatsAppDeliveryLog,
    getWhatsAppDeliverySummaryForReferral,
    dispatchWhatsApp,
    sendNewReferralWhatsApp,
    sendReferralAcceptedWhatsApp,
    sendReferralRejectedWhatsApp,
    sendDoctorBookingAlert,
    sendClinicBookingAlert,
    buildAppointmentConfirmedWhatsAppMessage,
    hasAppointmentConfirmedWhatsAppAlreadyBeenDispatched,
    sendAppointmentConfirmedWhatsApp,
    sendDoctorReferralAlert,
    sendClinicReferralAlert,
    sendAdminReferralAlert,
    processDeliveryStatusUpdate,
    _internal: {
        setProviderTransportForTesting,
        clearDispatchCacheForTesting,
    },
};


registerLazyModule("services/whatsappService", module.exports);
export default module.exports;
