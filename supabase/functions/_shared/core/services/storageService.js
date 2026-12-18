import mod from '../../overrides/storageService.js';
import { registerLazyModule } from '../registry.js';
registerLazyModule('services/storageService', mod);
export * from '../../overrides/storageService.js';
export default mod;
