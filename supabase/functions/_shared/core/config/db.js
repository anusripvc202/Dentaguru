import mod from '../../overrides/db.js';
import { registerLazyModule } from '../registry.js';
registerLazyModule('config/db', mod);
export * from '../../overrides/db.js';
export default mod;
