// GS HEALTH — Supabase Edge Function: referrals
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerReferralRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerReferralRoutes(router);

export const handler = createEdgeHandler({ name: 'referrals', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
