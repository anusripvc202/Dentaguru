// GS HEALTH — Supabase Edge Function: records
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerRecordRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerRecordRoutes(router);

export const handler = createEdgeHandler({ name: 'records', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
