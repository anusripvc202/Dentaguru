import mod from '../../overrides/smsService.js';
import { registerLazyModule } from '../registry.js';
registerLazyModule('services/smsService', mod);
export * from '../../overrides/smsService.js';
export default mod;
