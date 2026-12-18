// GS HEALTH — Supabase Edge Function: verification
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerVerificationRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerVerificationRoutes(router);

export const handler = createEdgeHandler({ name: 'verification', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
