// GS HEALTH — Supabase Edge Function: appointments
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { registerAppointmentRoutes, attachAdminMetricsInvalidator } from '../_shared/routes/index.js';

const router = createEdgeRouter();
attachAdminMetricsInvalidator(router);
registerAppointmentRoutes(router);

export const handler = createEdgeHandler({ name: 'appointments', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
