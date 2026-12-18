import { createRequire } from 'node:module';
import path from 'node:path';
import { pathToFileURL, fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const backendRequire = createRequire(path.resolve(__dirname, '..', 'package.json'));

export async function resolve(specifier, context, nextResolve) {
    if (specifier === '@supabase/supabase-js' || specifier.startsWith('npm:@supabase/supabase-js')) {
        const resolved = backendRequire.resolve('@supabase/supabase-js');
        return nextResolve(pathToFileURL(resolved).href, context);
    }
    if (specifier === 'bcryptjs' || specifier.startsWith('npm:bcryptjs')) {
        const resolved = backendRequire.resolve('bcryptjs');
        return nextResolve(pathToFileURL(resolved).href, context);
    }
    return nextResolve(specifier, context);
}
