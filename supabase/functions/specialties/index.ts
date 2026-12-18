// GS HEALTH — Supabase Edge Function: specialties
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerSpecialtyRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerSpecialtyRoutes(router);

export const handler = createEdgeHandler({ name: 'specialties', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
