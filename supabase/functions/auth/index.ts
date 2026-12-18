// GS HEALTH — Supabase Edge Function: auth
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerAuthRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerAuthRoutes(router);

export const handler = createEdgeHandler({ name: 'auth', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
