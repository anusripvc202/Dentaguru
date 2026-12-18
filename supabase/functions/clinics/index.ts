// GS HEALTH — Supabase Edge Function: clinics
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerClinicRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerClinicRoutes(router);

export const handler = createEdgeHandler({ name: 'clinics', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
