import mod from '../../overrides/secrets.js';
import { registerLazyModule } from '../registry.js';
registerLazyModule('config/secrets', mod);
export * from '../../overrides/secrets.js';
export default mod;
