// GS HEALTH — Supabase Edge Function: health
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerHealthRoutes } from '../_shared/routes/index.js';

const router = createEdgeRouter();
registerHealthRoutes(router);

export const handler = createEdgeHandler({ name: 'health', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
