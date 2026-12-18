import mod from '../../overrides/supabase.js';
import { registerLazyModule } from '../registry.js';
registerLazyModule('config/supabase', mod);
export * from '../../overrides/supabase.js';
export default mod;
