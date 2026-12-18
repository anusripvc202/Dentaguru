// GS HEALTH — Supabase Edge Function: assignments
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerAssignmentRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerAssignmentRoutes(router);

export const handler = createEdgeHandler({ name: 'assignments', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
