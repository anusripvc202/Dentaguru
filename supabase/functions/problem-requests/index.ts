// GS HEALTH — Supabase Edge Function: problem-requests
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerProblemRequestRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerProblemRequestRoutes(router);

export const handler = createEdgeHandler({ name: 'problem-requests', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
