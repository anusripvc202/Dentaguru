// GS HEALTH — Supabase Edge Function: availability
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerAvailabilityRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerAvailabilityRoutes(router);

export const handler = createEdgeHandler({ name: 'availability', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
