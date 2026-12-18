// GS HEALTH — Supabase Edge Function: admin
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerAdminRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerAdminRoutes(router);

export const handler = createEdgeHandler({ name: 'admin', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
