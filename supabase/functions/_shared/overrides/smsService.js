// =============================================================================
// GS HEALTH — Edge-Native SMS OTP Service (Pure Web `fetch()`, zero https.request)
// Supports On-Screen Staging Block, MSG91 v5, Fast2SMS Quick SMS (route=q), Twilio.
// =============================================================================
import { Buffer } from 'node:buffer';
import { process } from '../env.js';
import otpStoreService from '../core/services/otpStoreService.js';
const { isOnScreenOtpTestMode } = otpStoreService;

export function buildOtpMessage(otpCode) {
    return `Your GS HEALTH verification code is ${otpCode}. It is valid for 5 minutes. Do not share this code with anyone.`;
}

export function normalizePhoneNumber(phone) {
    if (!phone) return { isValid: false, cleanDigits: '', e164: '' };
    const cleanDigits = phone.toString().trim().replace(/[^0-9]/g, '');
    let e164 = '';
    if (cleanDigits.length === 10) e164 = `+91${cleanDigits}`;
    else if (cleanDigits.length === 12 && cleanDigits.startsWith('91')) e164 = `+${cleanDigits}`;
    else if (cleanDigits.length >= 10 && cleanDigits.length <= 15) {
        e164 = phone.toString().trim().startsWith('+') ? phone.toString().trim() : `+${cleanDigits}`;
    }
    const isValid = cleanDigits.length >= 10 && cleanDigits.length <= 15;
    return { isValid, cleanDigits, e164 };
}

export async function sendRealSmsOtp(phone, otpCode, options = {}) {
    const { isValid, cleanDigits, e164 } = normalizePhoneNumber(phone);
    if (!isValid) {
        return { success: false, reason: 'Invalid mobile phone number format. Minimum 10 digits required.' };
    }

    const isIndia = cleanDigits.length === 10 || (cleanDigits.length === 12 && cleanDigits.startsWith('91'));
    const phone10Digit = cleanDigits.length > 10 ? cleanDigits.slice(-10) : cleanDigits;
    const smsBody = buildOtpMessage(otpCode);

    // 0. Staging/Dev On-Screen OTP guard — blocks ALL real SMS HTTP calls
    if (isOnScreenOtpTestMode()) {
        return {
            success: true,
            simulated: true,
            onScreenOnly: true,
            deliveryMode: 'on_screen',
            blockedRealSms: true,
            gateway: 'OnScreenTest',
        };
    }

    // 1. MSG91 SendOTP v5 Integration (matches backend/src/services/smsService.js via native Web fetch)
    const msg91Key = (process.env.MSG91_AUTHKEY || process.env.MSG91_AUTH_KEY || '').trim();
    const msg91TemplateId = (process.env.MSG91_TEMPLATE_ID || '').trim();
    if (msg91Key && msg91TemplateId) {
        const msg91Mobile = e164.replace(/[^0-9]/g, '') || (isIndia ? `91${phone10Digit}` : cleanDigits);
        try {
            const expiryMinutes = String(process.env.MSG91_OTP_EXPIRY || '5').trim() || '5';
            const queryParams = new URLSearchParams({
                template_id: msg91TemplateId,
                mobile: msg91Mobile,
                otp: String(otpCode).trim(),
                otp_expiry: expiryMinutes,
            });
            const senderId = (process.env.MSG91_SENDER_ID || '').trim();
            if (senderId) {
                queryParams.set('sender', senderId);
            }
            const otpParamName = (process.env.MSG91_OTP_PARAM || '').trim();
            const postBody = JSON.stringify(
                otpParamName ? { [otpParamName]: String(otpCode).trim() } : {}
            );
            const resp = await fetch(`https://control.msg91.com/api/v5/otp?${queryParams.toString()}`, {
                method: 'POST',
                headers: {
                    authkey: msg91Key,
                    'Content-Type': 'application/json',
                },
                body: postBody,
                signal: AbortSignal.timeout(15_000),
            });
            const bodyText = await resp.text();
            let parsed = null;
            try { parsed = JSON.parse(bodyText); } catch (_) {}
            const typeLower = (parsed?.type || '').toString().trim().toLowerCase();
            const isSuccess = resp.status >= 200 && resp.status < 300 && (parsed ? typeLower === 'success' : true);
            if (isSuccess) {
                return { success: true, gateway: 'MSG91', statusCode: resp.status, response: bodyText, parsed };
            }
            const errorMessage = parsed?.message || 'MSG91 OTP dispatch failed';
            if (!process.env.FAST2SMS_API_KEY && !process.env.TWILIO_ACCOUNT_SID) {
                return { success: false, gateway: 'MSG91', statusCode: resp.status, error: errorMessage, response: bodyText };
            }
        } catch (err) {
            console.warn('⚠️ [MSG91] Error, falling back:', err.message);
            if (!process.env.FAST2SMS_API_KEY && !process.env.TWILIO_ACCOUNT_SID) {
                return { success: false, gateway: 'MSG91', error: err.message };
            }
        }
    }

    // 2. Fast2SMS Quick SMS Route (India +91)
    const fast2smsKey = (process.env.FAST2SMS_API_KEY || '').trim();
    if (fast2smsKey && isIndia) {
        try {
            const resp = await fetch('https://www.fast2sms.com/dev/bulkV2', {
                method: 'POST',
                headers: {
                    authorization: fast2smsKey,
                    'Content-Type': 'application/json',
                },
                body: JSON.stringify({
                    route: 'q',
                    message: smsBody,
                    language: 'english',
                    flash: 0,
                    numbers: phone10Digit,
                }),
                signal: AbortSignal.timeout(15_000),
            });
            const json = await resp.json().catch(() => ({}));
            if (resp.ok && json.return === true) {
                return { success: true, gateway: 'Fast2SMS', requestId: json.request_id, providerResponse: json };
            }
            console.warn('⚠️ [Fast2SMS] Delivery failed:', json.message || resp.status);
        } catch (err) {
            console.warn('⚠️ [Fast2SMS] Error, falling back:', err.message);
        }
    }

    // 3. Twilio REST API (Global / E.164)
    const twilioSid = (process.env.TWILIO_ACCOUNT_SID || '').trim();
    const twilioToken = (process.env.TWILIO_AUTH_TOKEN || '').trim();
    const twilioFrom = (process.env.TWILIO_PHONE_NUMBER || process.env.TWILIO_MESSAGING_SERVICE_SID || '').trim();
    if (twilioSid && twilioToken && twilioFrom) {
        try {
            const basic = Buffer.from(`${twilioSid}:${twilioToken}`).toString('base64');
            const resp = await fetch(
                `https://api.twilio.com/2010-04-01/Accounts/${encodeURIComponent(twilioSid)}/Messages.json`,
                {
                    method: 'POST',
                    headers: {
                        Authorization: `Basic ${basic}`,
                        'Content-Type': 'application/x-www-form-urlencoded',
                    },
                    body: new URLSearchParams({ To: e164, From: twilioFrom, Body: smsBody }),
                    signal: AbortSignal.timeout(15_000),
                },
            );
            const json = await resp.json().catch(() => ({}));
            if (resp.ok && json.sid) {
                return { success: true, gateway: 'Twilio', sid: json.sid };
            }
            return { success: false, gateway: 'Twilio', reason: json.message || `Twilio HTTP ${resp.status}` };
        } catch (err) {
            return { success: false, gateway: 'Twilio', reason: err.message };
        }
    }

    const nodeEnv = (process.env.NODE_ENV || 'development').trim().toLowerCase();
    if (nodeEnv === 'production') {
        return { success: false, reason: 'No SMS gateway configured for production.' };
    }
    return { success: true, simulated: true, gateway: 'DevSimulator' };
}

export async function checkFast2SmsBalance() {
    const key = (process.env.FAST2SMS_API_KEY || '').trim();
    if (!key) return { configured: false, balance: null };
    try {
        const resp = await fetch('https://www.fast2sms.com/dev/wallet', {
            method: 'GET',
            headers: { authorization: key },
            signal: AbortSignal.timeout(10_000),
        });
        const json = await resp.json().catch(() => ({}));
        return { configured: true, ok: resp.ok, ...json };
    } catch (err) {
        return { configured: true, ok: false, error: err.message };
    }
}

export default {
    sendRealSmsOtp,
    buildOtpMessage,
    normalizePhoneNumber,
    checkFast2SmsBalance,
};
