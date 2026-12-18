import mod from '../../overrides/notificationService.js';
import { registerLazyModule } from '../registry.js';
registerLazyModule('services/notificationService', mod);
export * from '../../overrides/notificationService.js';
export default mod;
