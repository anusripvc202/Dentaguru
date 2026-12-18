#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');

const specs = [
    ['api', 'registerAllRoutes'],
    ['auth', 'registerAuthRoutes'],
    ['appointments', 'registerAppointmentRoutes'],
    ['availability', 'registerAvailabilityRoutes'],
    ['clinics', 'registerClinicRoutes'],
    ['problem-requests', 'registerProblemRequestRoutes'],
    ['referrals', 'registerReferralRoutes'],
    ['records', 'registerRecordRoutes'],
    ['chat', 'registerChatRoutes'],
    ['upload', 'registerUploadRoutes'],
    ['verification', 'registerVerificationRoutes'],
    ['districts', 'registerDistrictRoutes'],
    ['assignments', 'registerAssignmentRoutes'],
    ['specialties', 'registerSpecialtyRoutes'],
    ['locations', 'registerLocationRoutes'],
    ['admin', 'registerAdminRoutes'],
    ['health', 'registerHealthRoutes'],
];

for (const [name, fn] of specs) {
    const dir = path.join(ROOT, 'supabase', 'functions', name);
    fs.mkdirSync(dir, { recursive: true });
    const attach = name === 'api' || name === 'health' ? '' : 'attachAdminMetricsInvalidator(router);\n';
    const extraImport = name === 'api' || name === 'health' ? '' : ', attachAdminMetricsInvalidator';
    const code = `// GS HEALTH — Supabase Edge Function: ${name}
import { createEdgeRouter, createEdgeHandler } from '../_shared/edgeHttp.js';
import { ${fn}${extraImport} } from '../_shared/routes/index.js';

const router = createEdgeRouter();
${attach}${fn}(router);

export const handler = createEdgeHandler({ name: '${name}', router });
export { router };

const denoGlobal = globalThis['Deno'];
if (denoGlobal && typeof denoGlobal.serve === 'function') {
  denoGlobal.serve(handler);
}
`;
    fs.writeFileSync(path.join(dir, 'index.ts'), code, 'utf8');
}

console.log(`✅ Generated all ${specs.length} Supabase Edge Function entrypoints in supabase/functions/`);
