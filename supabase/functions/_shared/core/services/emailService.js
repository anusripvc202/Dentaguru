// Auto-ported from backend/src/services/emailService.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "dotenv": return { config: () => ({ parsed: {} }) };
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in services/emailService`);
  }
}

require('dotenv').config();

/**
 * DentaGuru Email Service
 * 
 * Email OTP Authentication is handled exclusively by Supabase Auth (Supabase Client in Flutter app),
 * with email delivery routed through Resend Custom SMTP.
 * 
 * Nodemailer, Gmail SMTP, and in-memory email OTP generation have been completely removed.
 */
const sendOtpEmail = async (toEmail, otpCode, isPasswordReset = false) => {
    console.log(`ℹ️ Email OTP for [${toEmail}] is managed exclusively by Supabase Auth with Resend Custom SMTP.`);
    return { success: true, message: 'Email OTP handled by Supabase Auth.' };
};

module.exports = {
    sendOtpEmail,
};


registerLazyModule("services/emailService", module.exports);
export default module.exports;
