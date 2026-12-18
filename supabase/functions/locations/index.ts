// GS HEALTH — Supabase Edge Function: locations
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerLocationRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerLocationRoutes(router);

export const handler = createEdgeHandler({ name: 'locations', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
