// GS HEALTH — Supabase Edge Function: api
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerAllRoutes } from '../_shared/routes/index.js';

const router = createEdgeRouter();
registerAllRoutes(router);

export const handler = createEdgeHandler({ name: 'api', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
