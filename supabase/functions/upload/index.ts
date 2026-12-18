// GS HEALTH — Supabase Edge Function: upload
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerUploadRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerUploadRoutes(router);

export const handler = createEdgeHandler({ name: 'upload', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
