// GS HEALTH — Supabase Edge Function: districts
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerDistrictRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerDistrictRoutes(router);

export const handler = createEdgeHandler({ name: 'districts', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
