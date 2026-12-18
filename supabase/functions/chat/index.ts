// GS HEALTH — Supabase Edge Function: chat
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerChatRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerChatRoutes(router);

export const handler = createEdgeHandler({ name: 'chat', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
