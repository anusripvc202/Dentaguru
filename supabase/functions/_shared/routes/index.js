// =============================================================================
// GS HEALTH — Modular Domain Route Registrars for Supabase Edge Functions
// 100% 1-to-1 route, HTTP method, middleware & RBAC parity with backend/src/routes/api.js
// =============================================================================
import '../core/preload.js';

import auth from '../core/controllers/authController.js';
import appointments from '../core/controllers/appointmentController.js';
import clinics from '../core/controllers/clinicController.js';
import upload from '../core/controllers/uploadController.js';
import chat from '../core/controllers/chatController.js';
import records from '../core/controllers/recordController.js';
import problemRequests from '../core/controllers/problemRequestController.js';
import verification from '../core/controllers/verificationController.js';
import referrals from '../core/controllers/referralController.js';
import availability from '../core/controllers/availabilityController.js';
import specialties from '../core/controllers/specialtyController.js';
import districts from '../core/controllers/districtController.js';
import assignments from '../core/controllers/assignmentController.js';
import doctorActivityCalendar from '../core/controllers/doctorActivityCalendarController.js';
import requestsReferralsCalendar from '../core/controllers/requestsReferralsCalendarController.js';
import adminActivityCalendar from '../core/controllers/adminActivityCalendarController.js';
import adminDataExport from '../core/controllers/adminDataExportController.js';
import adminDashboardMetrics from '../core/controllers/adminDashboardMetricsController.js';
import locations from '../core/controllers/locationController.js';
import sponsoredAds from '../core/controllers/sponsoredAdsController.js';

import authMiddleware from '../core/middleware/auth.js';
import apiCacheService from '../core/services/apiCacheService.js';
import { checkSupabaseHealth } from '../overrides/supabase.js';
import { isPostgresConnected } from '../overrides/db.js';
import { isCloudEnv } from '../overrides/secrets.js';
import { process } from '../env.js';

const {
    authenticateJWT,
    optionalAuth,
    requireMainAdmin,
    requirePermission,
    enforceSubAdminPermissionIfAuthenticated,
    requireChatAccess,
} = authMiddleware;

const { cacheResponse, invalidateOnSuccess, invalidateNamespace } = apiCacheService;

const allowSelfPatientOrPermission = (requiredPermission, alternativePermissions = []) => {
    const checker = requirePermission(requiredPermission, alternativePermissions);
    return (req, res, next) => {
        const callerRoleLower = String(req.user?.role || '').trim().toLowerCase();
        if (callerRoleLower === 'patient' && String(req.user?.id || '').trim() === String(req.params?.patientId || '').trim()) {
            return next();
        }
        return checker(req, res, next);
    };
};

export function attachAdminMetricsInvalidator(router) {
    router.use((req, res, next) => {
        if (req.method === 'POST' || req.method === 'PUT' || req.method === 'PATCH' || req.method === 'DELETE') {
            const p = req.path || '';
            const isTransient =
                p.startsWith('/auth/login') ||
                p.startsWith('/auth/otp') ||
                p.startsWith('/auth/msg91') ||
                p.startsWith('/auth/refresh') ||
                p.startsWith('/notifications') ||
                p.startsWith('/chat');
            if (!isTransient) {
                res.on('finish', () => {
                    if (res.statusCode >= 200 && res.statusCode < 300) {
                        invalidateNamespace('admin_metrics');
                    }
                });
            }
        }
        return next();
    });
}

// 1. AUTH, PATIENTS & SUB-ADMINS
export function registerAuthRoutes(router) {
    router.post('/auth/register', auth.register);
    router.post('/auth/login', auth.login);
    router.post('/auth/otp/request', auth.requestOTP);
    router.post('/auth/otp/verify', auth.verifyOTP);
    router.post('/auth/msg91/verify-access-token', auth.verifyOTP);
    router.get('/auth/patient/profile', authenticateJWT, auth.getPatientProfile);
    router.put('/auth/patient/profile', authenticateJWT, auth.updatePatientProfile);
    router.patch('/auth/patient/profile', authenticateJWT, auth.updatePatientProfile);
    router.put('/auth/admin/profile', authenticateJWT, auth.updateAdminProfile);
    router.patch('/auth/admin/profile', authenticateJWT, auth.updateAdminProfile);
    router.put('/auth/clinic/profile', authenticateJWT, auth.updateClinicManagerProfile);
    router.patch('/auth/clinic/profile', authenticateJWT, auth.updateClinicManagerProfile);
    router.post('/auth/forgot-password', auth.forgotPassword);
    router.post('/auth/reset-password', auth.resetPassword);
    router.post('/auth/refresh', auth.refreshToken);
    router.post('/auth/logout', authenticateJWT, auth.logoutCurrentDevice);
    router.get('/auth/sessions', authenticateJWT, auth.getActiveSessions);
    router.delete('/auth/sessions/:sessionId', authenticateJWT, auth.revokeDeviceSession);
    router.post('/auth/sessions/logout-all', authenticateJWT, auth.logoutAllDevices);
    router.get('/auth/realtime-token', authenticateJWT, auth.getRealtimeToken);
    router.post('/auth/realtime-token', authenticateJWT, auth.getRealtimeToken);
    router.post('/auth/supabase-sync', auth.supabaseAuthSync);
    router.post('/auth/biometric', authenticateJWT, auth.saveBiometric);
    router.put('/auth/fcm-token', authenticateJWT, auth.updateFcmToken);
    router.delete('/auth/delete-account', authenticateJWT, auth.deleteMyAccount);
    router.post('/auth/delete-account', authenticateJWT, auth.deleteMyAccount);
    router.post('/auth/reset-db', authenticateJWT, requireMainAdmin, auth.resetDatabase);

    // Patient directory, tracking & doctor-scoped patients
    router.get('/admin/patients', authenticateJWT, requirePermission('PATIENT_VIEW'), auth.getPatients);
    router.get('/patients', authenticateJWT, requirePermission('PATIENT_VIEW'), auth.getPatients);
    router.get('/admin/patients/:id/tracking', authenticateJWT, requirePermission('PATIENT_VIEW'), auth.getAdminPatientTracking);
    router.get('/patients/:id/tracking', authenticateJWT, requirePermission('PATIENT_VIEW'), auth.getAdminPatientTracking);
    router.get('/admin/patients/:id', authenticateJWT, requirePermission('PATIENT_VIEW'), auth.getPatientById);
    router.get('/patients/:id', authenticateJWT, requirePermission('PATIENT_VIEW'), auth.getPatientById);
    router.get('/doctor/patients', authenticateJWT, auth.getDoctorPatients);
    router.get('/doctor/my-patients', authenticateJWT, auth.getDoctorPatients);
    router.get('/dentist/patients', authenticateJWT, auth.getDoctorPatients);
    router.get('/doctor/patients/:id', authenticateJWT, auth.getDoctorPatientById);
    router.get('/dentist/patients/:id', authenticateJWT, auth.getDoctorPatientById);
    router.put('/admin/patients/:id/district', authenticateJWT, requireMainAdmin, auth.updatePatientDistrictByAdmin);
    router.patch('/admin/patients/:id/district', authenticateJWT, requireMainAdmin, auth.updatePatientDistrictByAdmin);
    router.delete('/admin/patients/:id', authenticateJWT, requireMainAdmin, auth.deletePatientAccount);

    // Sub-Admin / Coordinator RBAC Management
    router.post('/admin/sub-admins', authenticateJWT, requireMainAdmin, auth.createSubAdmin);
    router.get('/admin/sub-admins', authenticateJWT, requireMainAdmin, auth.getSubAdmins);
    router.put('/admin/sub-admins/:id', authenticateJWT, requireMainAdmin, auth.updateSubAdmin);
    router.patch('/admin/sub-admins/:id/status', authenticateJWT, requireMainAdmin, auth.toggleSubAdminStatus);
    router.delete('/admin/sub-admins/:id', authenticateJWT, requireMainAdmin, auth.deleteSubAdmin);
    router.get('/admin/sub-admins/:id/permissions', authenticateJWT, requireMainAdmin, auth.getSubAdminPermissions);
    router.put('/admin/sub-admins/:id/permissions', authenticateJWT, requireMainAdmin, auth.updateSubAdminPermissions);
    router.get('/admin/sub-admins/:id/assignment-history', authenticateJWT, requireMainAdmin, auth.getSubAdminAssignmentHistory);
}

// 2. PATIENT PROBLEM REQUESTS
export function registerProblemRequestRoutes(router) {
    router.post('/patient/problem-requests', authenticateJWT, problemRequests.createProblemRequest);
    router.get('/patient/problem-requests', authenticateJWT, problemRequests.getPatientProblemRequests);
    router.get('/patient/suggested-dentists', authenticateJWT, problemRequests.getSuggestedDentists);
    router.get('/dentist/assigned-requests', authenticateJWT, problemRequests.getDentistAssignedRequests);
    router.get('/dentist/problem-requests', authenticateJWT, problemRequests.getDentistAssignedRequests);
    router.patch('/problem-requests/:id/accept', authenticateJWT, problemRequests.acceptProblemRequest);
    router.post('/problem-requests/:id/accept', authenticateJWT, problemRequests.acceptProblemRequest);
    router.patch('/dentist/problem-requests/:id/accept', authenticateJWT, problemRequests.acceptProblemRequest);
    router.patch('/problem-requests/:id/decline', authenticateJWT, problemRequests.declineProblemRequest);
    router.post('/problem-requests/:id/decline', authenticateJWT, problemRequests.declineProblemRequest);
    router.patch('/dentist/problem-requests/:id/decline', authenticateJWT, problemRequests.declineProblemRequest);
    router.get('/admin/problem-requests', authenticateJWT, requirePermission('ASSIGNMENT_VIEW', ['PROBLEM_VIEW']), problemRequests.getAdminProblemRequests);
    router.patch('/admin/problem-requests/:id/review', authenticateJWT, requirePermission('PROBLEM_UPDATE', ['ASSIGNMENT_CREATE']), problemRequests.markAdminReviewed);
    router.patch('/problem-requests/:id/review', authenticateJWT, requirePermission('PROBLEM_UPDATE', ['ASSIGNMENT_CREATE']), problemRequests.markAdminReviewed);
    router.post('/admin/problem-requests/:id/suggest-dentist', authenticateJWT, requirePermission('ASSIGNMENT_CREATE'), problemRequests.suggestDentist);
    router.post('/problem-requests/:id/suggest-dentist', authenticateJWT, requirePermission('ASSIGNMENT_CREATE'), problemRequests.suggestDentist);
    router.patch('/problem-requests/:id/coordinator-status', authenticateJWT, requirePermission('PROBLEM_UPDATE', ['ASSIGNMENT_CREATE']), problemRequests.updateCoordinatorStatus);
    router.patch('/admin/problem-requests/:id/coordinator-status', authenticateJWT, requirePermission('PROBLEM_UPDATE', ['ASSIGNMENT_CREATE']), problemRequests.updateCoordinatorStatus);
    router.delete('/admin/problem-requests/:id', authenticateJWT, requirePermission('PROBLEM_UPDATE'), problemRequests.deleteProblemRequest);
    router.delete('/patient/problem-requests/:id', authenticateJWT, problemRequests.deleteProblemRequest);
}

// 3. DISTRICTS & COORDINATOR DASHBOARD
export function registerDistrictRoutes(router) {
    router.get('/districts', optionalAuth, cacheResponse('districts'), districts.getDistricts);
    router.get('/admin/districts', authenticateJWT, requireMainAdmin, districts.getAdminDistricts);
    router.post('/admin/districts', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['districts']), districts.createDistrict);
    router.put('/admin/districts/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['districts']), districts.updateDistrict);
    router.patch('/admin/districts/:id/status', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['districts']), districts.toggleDistrictStatus);
    router.get('/admin/sub-admins/:id/districts', authenticateJWT, districts.getSubAdminDistricts);
    router.post('/admin/sub-admins/:id/districts', authenticateJWT, requireMainAdmin, districts.assignSubAdminDistricts);
    router.delete('/admin/sub-admins/:id/districts/:districtId', authenticateJWT, requireMainAdmin, districts.removeSubAdminDistrict);
    router.get('/coordinator/dashboard', authenticateJWT, districts.getCoordinatorDashboard);
}

// 4. PATIENT ASSIGNMENTS & AUDIT TRAIL
export function registerAssignmentRoutes(router) {
    router.post('/patient-assignments', authenticateJWT, requirePermission('ASSIGNMENT_CREATE', ['PATIENT_ASSIGN']), assignments.assignPatientToDoctor);
    router.post('/patient-assignments/reassign', authenticateJWT, requirePermission('ASSIGNMENT_CREATE', ['PATIENT_REASSIGN']), assignments.reassignPatient);
    router.get('/patient-assignments/history', authenticateJWT, requirePermission('ASSIGNMENT_VIEW', ['ASSIGNMENT_HISTORY_VIEW']), assignments.getAssignmentHistory);
    router.get('/patient-assignments/patient/:patientId', authenticateJWT, allowSelfPatientOrPermission('ASSIGNMENT_VIEW', ['PATIENT_VIEW']), assignments.getPatientTimeline);
    router.get('/admin/reports/assignment-statistics', authenticateJWT, requirePermission('REPORT_VIEW', ['REPORT_ASSIGNMENT_VIEW']), assignments.getAssignmentStatistics);
    router.get('/admin/reports/districts', authenticateJWT, requirePermission('REPORT_VIEW', ['REPORT_DISTRICT_VIEW']), assignments.getDistrictReports);
}

// 5. CERTIFICATE VERIFICATION
export function registerVerificationRoutes(router) {
    router.get('/admin/dentists/verification', authenticateJWT, verification.getDentistsForVerification);
    router.get('/admin/doctors/verification', authenticateJWT, verification.getDentistsForVerification);
    router.patch('/admin/dentists/:id/verify', authenticateJWT, verification.verifyDentist);
    router.patch('/admin/doctors/:id/verify', authenticateJWT, verification.verifyDentist);
    router.get('/admin/clinics/verification', authenticateJWT, verification.getClinicsForVerification);
    router.patch('/admin/clinics/:id/verify', authenticateJWT, verification.verifyClinic);
    router.get('/admin/verification/certificate/:entityType/:id', authenticateJWT, verification.viewOrDownloadCertificate);
    router.get('/admin/verification/audit-history/:entityType/:id', authenticateJWT, verification.getVerificationAuditHistory);
    router.post('/admin/verification/request-upload/:entityType/:id', authenticateJWT, verification.requestCertificateUpload);
    router.get('/verification/my-status', authenticateJWT, verification.getMyVerificationStatus);
    router.post('/verification/doctors/:id/certificate', authenticateJWT, verification.uploadDoctorCertificate);
    router.post('/verification/dentists/:id/certificate', authenticateJWT, verification.uploadDoctorCertificate);
    router.post('/verification/clinics/:id/certificate', authenticateJWT, verification.uploadClinicCertificate);
}

// 6. APPOINTMENTS, NOTIFICATIONS & VISITS CALENDARS
export function registerAppointmentRoutes(router) {
    router.post('/appointments', authenticateJWT, appointments.bookAppointment);
    router.get('/appointments', authenticateJWT, appointments.getAppointments);
    router.post('/appointments/locks', authenticateJWT, availability.acquireSlotLock);
    router.delete('/appointments/locks/:lockId', authenticateJWT, availability.releaseSlotLock);
    router.patch('/appointments/:id/accept', authenticateJWT, appointments.acceptAppointment);
    router.put('/appointments/:id/accept', authenticateJWT, appointments.acceptAppointment);
    router.post('/appointments/:id/accept', authenticateJWT, appointments.acceptAppointment);
    router.patch('/appointments/:id/reject', authenticateJWT, appointments.rejectAppointment);
    router.put('/appointments/:id/reject', authenticateJWT, appointments.rejectAppointment);
    router.post('/appointments/:id/reject', authenticateJWT, appointments.rejectAppointment);
    router.patch('/appointments/:id/reschedule', authenticateJWT, appointments.rescheduleAppointment);
    router.put('/appointments/:id', authenticateJWT, appointments.rescheduleAppointment);
    router.patch('/appointments/:id/cancel', authenticateJWT, appointments.cancelAppointment);
    router.delete('/appointments/:id', authenticateJWT, appointments.cancelAppointment);
    router.patch('/appointments/:id/complete', authenticateJWT, appointments.completeConsultation);
    router.patch('/appointments/:id/start', authenticateJWT, appointments.startConsultation);
    router.post('/appointments/:id/start', authenticateJWT, appointments.startConsultation);
    router.patch('/appointments/:id/delay', authenticateJWT, appointments.markConsultationDelayed);
    router.post('/appointments/:id/delay', authenticateJWT, appointments.markConsultationDelayed);
    router.patch('/appointments/:id/no-show', authenticateJWT, appointments.markPatientNoShow);
    router.post('/appointments/:id/no-show', authenticateJWT, appointments.markPatientNoShow);
    router.post('/appointments/:id/delay-response', authenticateJWT, appointments.submitPatientDelayResponse);
    router.patch('/appointments/:id/reschedule-request', authenticateJWT, appointments.submitPatientDelayResponse);

    router.get('/scheduling/rules', optionalAuth, availability.getSchedulingRules);
    router.put('/scheduling/rules', authenticateJWT, availability.updateSchedulingRules);
    router.patch('/scheduling/rules', authenticateJWT, availability.updateSchedulingRules);
    router.get('/scheduling/live-status', authenticateJWT, appointments.getLiveSchedulingStatus);

    router.get('/visits-calendar/doctor', authenticateJWT, appointments.getDoctorVisitsCalendar);
    router.get('/doctor/visits-calendar', authenticateJWT, appointments.getDoctorVisitsCalendar);
    router.get('/visits-calendar/admin', authenticateJWT, requirePermission('APPOINTMENT_VIEW'), appointments.getAdminGlobalVisitsCalendar);
    router.get('/admin/visits-calendar', authenticateJWT, requirePermission('APPOINTMENT_VIEW'), appointments.getAdminGlobalVisitsCalendar);

    router.get('/notifications', authenticateJWT, appointments.getNotifications);
    router.put('/notifications/read-all', authenticateJWT, appointments.markAllNotificationsRead);
    router.patch('/notifications/read-all', authenticateJWT, appointments.markAllNotificationsRead);
    router.put('/notifications/:id/read', authenticateJWT, appointments.markNotificationRead);
    router.patch('/notifications/:id/read', authenticateJWT, appointments.markNotificationRead);
}

// 7. DOCTOR AVAILABILITY & SMART SCHEDULING
export function registerAvailabilityRoutes(router) {
    router.get('/doctor-availability/settings', optionalAuth, availability.getDoctorSchedule);
    router.put('/doctor-availability/settings', authenticateJWT, availability.updateDoctorSchedule);
    router.patch('/doctor-availability/settings', authenticateJWT, availability.updateDoctorSchedule);
    router.get('/doctor-availability/released-slots', optionalAuth, availability.getReleasedSlots);
    router.get('/doctor-availability/schedule', optionalAuth, availability.getDoctorSchedule);
    router.put('/doctor-availability/schedule', authenticateJWT, availability.updateDoctorSchedule);
    router.post('/doctor-availability/schedule', authenticateJWT, availability.updateDoctorSchedule);
    router.post('/doctor-availability/generate-slots', optionalAuth, availability.generateSlots);
    router.get('/doctor-availability/blocked-dates', optionalAuth, availability.getBlockedDates);
    router.post('/doctor-availability/block-date', authenticateJWT, availability.blockDoctorDate);
    router.patch('/doctor-availability/block-date', authenticateJWT, availability.updateBlockedDateStatus);
    router.put('/doctor-availability/block-date', authenticateJWT, availability.updateBlockedDateStatus);
    router.delete('/doctor-availability/block-date', authenticateJWT, availability.unblockDoctorDate);
    router.post('/doctor-availability/block-slot', authenticateJWT, availability.blockTimeSlot);
    router.delete('/doctor-availability/block-slot', authenticateJWT, availability.unblockTimeSlot);
    router.get('/doctor-availability', optionalAuth, availability.getDoctorAvailability);
    router.post('/doctor-availability', authenticateJWT, availability.saveDoctorAvailability);
    router.delete('/doctor-availability', authenticateJWT, availability.deleteDoctorAvailability);
    router.get('/patient/doctor-preferences', authenticateJWT, availability.getPatientDoctorPreferences);
    router.put('/patient/doctor-preferences', authenticateJWT, availability.upsertPatientDoctorPreference);
    router.post('/patient/doctor-preferences', authenticateJWT, availability.upsertPatientDoctorPreference);
}

// 8. CLINICS, DOCTORS & FAVOURITES
export function registerClinicRoutes(router) {
    router.post('/clinics/ad-requests', authenticateJWT, clinics.submitClinicAdRequest);
    router.post('/clinics', authenticateJWT, invalidateOnSuccess(['clinics', 'dentists']), clinics.registerClinicProfile);
    router.get('/clinics', optionalAuth, cacheResponse('clinics'), clinics.getClinics);
    router.put('/clinics/:id', authenticateJWT, invalidateOnSuccess(['clinics', 'dentists']), clinics.updateClinicDepartments);
    router.post('/clinics/:id/cover-photo', authenticateJWT, invalidateOnSuccess(['clinics']), clinics.uploadClinicCoverPhoto);
    router.delete('/clinics/:id/cover-photo', authenticateJWT, invalidateOnSuccess(['clinics']), clinics.removeClinicCoverPhoto);
    router.patch('/clinics/:id/departments', authenticateJWT, invalidateOnSuccess(['clinics', 'dentists']), clinics.updateClinicDepartments);
    router.delete('/clinics/:id', authenticateJWT, invalidateOnSuccess(['clinics', 'dentists']), clinics.deleteClinic);
    router.get('/clinics/:clinicId/dentists', optionalAuth, cacheResponse('dentists'), clinics.getClinicDentists);
    router.get('/clinics/:clinicId/doctors', optionalAuth, cacheResponse('dentists'), clinics.getClinicDentists);
    router.post('/clinics/:clinicId/doctors/associate', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.associateClinicDoctor);
    router.post('/clinics/:clinicId/doctors', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.addClinicDoctor);
    router.post('/clinics/:clinicId/dentists', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.addClinicDoctor);
    router.delete('/clinics/:clinicId/doctors/:doctorId', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.removeDoctorFromClinic);

    router.get('/dentists/languages', optionalAuth, cacheResponse('dentists'), clinics.getAvailableDoctorLanguages);
    router.get('/doctors/languages', optionalAuth, cacheResponse('dentists'), clinics.getAvailableDoctorLanguages);
    router.get('/dentists', optionalAuth, cacheResponse('dentists'), clinics.getAllDentists);
    router.get('/doctors', optionalAuth, cacheResponse('dentists'), clinics.getAllDentists);
    router.get('/admin/dentists', authenticateJWT, clinics.getAdminDentists);
    router.get('/admin/doctors', authenticateJWT, clinics.getAdminDentists);
    router.get('/dentists/:id', optionalAuth, clinics.getDoctorById);
    router.get('/doctors/:id', optionalAuth, clinics.getDoctorById);
    router.patch('/dentists/:id/availability', authenticateJWT, invalidateOnSuccess(['dentists']), clinics.updateDoctorAvailability);
    router.put('/dentists/:id/availability', authenticateJWT, invalidateOnSuccess(['dentists']), clinics.updateDoctorAvailability);
    router.post('/dentists/:id/availability', authenticateJWT, invalidateOnSuccess(['dentists']), clinics.updateDoctorAvailability);
    router.patch('/doctors/:id/availability', authenticateJWT, invalidateOnSuccess(['dentists']), clinics.updateDoctorAvailability);
    router.put('/doctors/:id/availability', authenticateJWT, invalidateOnSuccess(['dentists']), clinics.updateDoctorAvailability);
    router.post('/doctors/:id/availability', authenticateJWT, invalidateOnSuccess(['dentists']), clinics.updateDoctorAvailability);
    router.put('/dentists/:id/profile', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.updateDoctorProfile);
    router.patch('/dentists/:id/profile', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.updateDoctorProfile);
    router.put('/doctors/:id/profile', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.updateDoctorProfile);
    router.patch('/doctors/:id/profile', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.updateDoctorProfile);
    router.patch('/admin/dentists/:id/status', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['dentists']), clinics.updateDoctorAccountStatus);
    router.patch('/admin/doctors/:id/status', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['dentists']), clinics.updateDoctorAccountStatus);
    router.delete('/dentists/:id', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.deleteDentist);
    router.delete('/doctors/:id', authenticateJWT, invalidateOnSuccess(['dentists', 'clinics']), clinics.deleteDentist);
    router.delete('/admin/dentists/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['dentists', 'clinics']), clinics.deleteDentist);
    router.delete('/admin/doctors/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['dentists', 'clinics']), clinics.deleteDentist);

    // Patient Favourites
    router.get('/patient/my-doctors', authenticateJWT, clinics.getPatientDoctors);
    router.post('/patient/my-doctors', authenticateJWT, clinics.addPatientDoctor);
    router.delete('/patient/my-doctors/:doctorId', authenticateJWT, clinics.removePatientDoctor);
    router.delete('/patient/my-doctors', authenticateJWT, clinics.removePatientDoctor);
    router.get('/patient/my-clinics', authenticateJWT, clinics.getPatientFavouriteClinics);
    router.post('/patient/my-clinics', authenticateJWT, clinics.addPatientFavouriteClinic);
    router.delete('/patient/my-clinics/:clinicId', authenticateJWT, clinics.removePatientFavouriteClinic);
    router.delete('/patient/my-clinics', authenticateJWT, clinics.removePatientFavouriteClinic);

    // Doctor Favourites & Specialist Search
    router.get('/doctor/specialists/search', authenticateJWT, clinics.searchSpecialistsForDoctor);
    router.get('/doctor/favourite-doctors', authenticateJWT, clinics.getDoctorFavouriteDoctors);
    router.post('/doctor/favourite-doctors', authenticateJWT, clinics.addDoctorFavouriteDoctor);
    router.delete('/doctor/favourite-doctors/:doctorId', authenticateJWT, clinics.removeDoctorFavouriteDoctor);
    router.delete('/doctor/favourite-doctors', authenticateJWT, clinics.removeDoctorFavouriteDoctor);
    router.get('/doctor/my-doctors', authenticateJWT, clinics.getDoctorFavouriteDoctors);
    router.post('/doctor/my-doctors', authenticateJWT, clinics.addDoctorFavouriteDoctor);
    router.delete('/doctor/my-doctors/:doctorId', authenticateJWT, clinics.removeDoctorFavouriteDoctor);
    router.get('/doctor/favourite-clinics', authenticateJWT, clinics.getDoctorFavouriteClinics);
    router.post('/doctor/favourite-clinics', authenticateJWT, clinics.addDoctorFavouriteClinic);
    router.delete('/doctor/favourite-clinics/:clinicId', authenticateJWT, clinics.removeDoctorFavouriteClinic);
    router.delete('/doctor/favourite-clinics', authenticateJWT, clinics.removeDoctorFavouriteClinic);
    router.get('/doctor/my-clinics', authenticateJWT, clinics.getDoctorFavouriteClinics);
    router.post('/doctor/my-clinics', authenticateJWT, clinics.addDoctorFavouriteClinic);
    router.delete('/doctor/my-clinics/:clinicId', authenticateJWT, clinics.removeDoctorFavouriteClinic);
    router.delete('/doctor/my-clinics', authenticateJWT, clinics.removeDoctorFavouriteClinic);

    // Clinic Patients, Referral Destinations & Favourites
    router.get('/clinic/patients', authenticateJWT, clinics.getClinicPatients);
    router.get('/clinic/my-patients', authenticateJWT, clinics.getClinicPatients);
    router.get('/clinic/patients/:id', authenticateJWT, clinics.getClinicPatientById);
    router.get('/clinic/referrals/destinations', authenticateJWT, clinics.searchClinicReferralDestinations);
    router.get('/clinic/favourite-doctors', authenticateJWT, clinics.getClinicFavouriteDoctors);
    router.post('/clinic/favourite-doctors', authenticateJWT, clinics.addClinicFavouriteDoctor);
    router.delete('/clinic/favourite-doctors/:doctorId', authenticateJWT, clinics.removeClinicFavouriteDoctor);
    router.delete('/clinic/favourite-doctors', authenticateJWT, clinics.removeClinicFavouriteDoctor);
    router.get('/clinic/my-doctors', authenticateJWT, clinics.getClinicFavouriteDoctors);
    router.post('/clinic/my-doctors', authenticateJWT, clinics.addClinicFavouriteDoctor);
    router.delete('/clinic/my-doctors/:doctorId', authenticateJWT, clinics.removeClinicFavouriteDoctor);
    router.delete('/clinic/my-doctors', authenticateJWT, clinics.removeClinicFavouriteDoctor);
    router.get('/clinic/favourite-clinics', authenticateJWT, clinics.getClinicFavouriteClinics);
    router.post('/clinic/favourite-clinics', authenticateJWT, clinics.addClinicFavouriteClinic);
    router.delete('/clinic/favourite-clinics/:clinicId', authenticateJWT, clinics.removeClinicFavouriteClinic);
    router.delete('/clinic/favourite-clinics', authenticateJWT, clinics.removeClinicFavouriteClinic);
    router.get('/clinic/my-clinics', authenticateJWT, clinics.getClinicFavouriteClinics);
    router.post('/clinic/my-clinics', authenticateJWT, clinics.addClinicFavouriteClinic);
    router.delete('/clinic/my-clinics/:clinicId', authenticateJWT, clinics.removeClinicFavouriteClinic);
    router.delete('/clinic/my-clinics', authenticateJWT, clinics.removeClinicFavouriteClinic);
}

// 9. UPLOAD & SIGNED STORAGE URLS
export function registerUploadRoutes(router) {
    router.post('/upload', authenticateJWT, upload.uploadFile);
    router.get('/upload/signed-url', authenticateJWT, upload.getSignedFileUrl);
}

// 10. CHAT
export function registerChatRoutes(router) {
    router.get('/chat/conversations', authenticateJWT, requireChatAccess, chat.getConversations);
    router.get('/chat/messages', authenticateJWT, requireChatAccess, chat.getMessages);
    router.post('/chat/send', authenticateJWT, requireChatAccess, chat.sendMessage);
    router.post('/chat/read', authenticateJWT, requireChatAccess, chat.markRoomRead);
    router.patch('/chat/read', authenticateJWT, requireChatAccess, chat.markRoomRead);
    router.post('/chat/clear', authenticateJWT, requireChatAccess, chat.clearMessages);
    router.delete('/chat/clear', authenticateJWT, requireChatAccess, chat.clearMessages);
    router.get('/chat/audit-logs', authenticateJWT, requireMainAdmin, chat.getAuditLogs);
}

// 11. MEDICAL RECORDS & PRESCRIPTIONS
export function registerRecordRoutes(router) {
    router.get('/records/shared-with-doctor', authenticateJWT, records.getSharedRecordsForDoctor);
    router.get('/records/shared-with-clinic', authenticateJWT, records.getSharedRecordsForClinic);
    router.get('/records', authenticateJWT, records.getPatientRecords);
    router.post('/records/share', authenticateJWT, records.shareRecordsWithDoctor);
    router.post('/records/share-clinic', authenticateJWT, records.shareRecordsWithClinics);
    router.post('/records', authenticateJWT, records.createRecord);
    router.put('/records/:id', authenticateJWT, records.updateRecord);
    router.patch('/records/:id', authenticateJWT, records.updateRecord);
    router.delete('/records/:id', authenticateJWT, records.deleteRecord);
    router.post('/records/:id/revoke-share', authenticateJWT, records.revokeRecordShare);
    router.delete('/records/:id/share/:doctorId', authenticateJWT, records.revokeRecordShare);
    router.post('/records/:id/revoke-clinic-share', authenticateJWT, records.revokeClinicRecordShare);
    router.delete('/records/:id/share-clinic/:clinicId', authenticateJWT, records.revokeClinicRecordShare);
    router.get('/records/:id/access', authenticateJWT, records.getRecordFileAccess);
}

// 12. REFERRALS & WHATSAPP WEBHOOKS
const authenticateReferralJWT = (req, res, next) => {
    const isLocalTest = !isCloudEnv() && String(process.env.NODE_ENV || '').trim().toLowerCase() === 'test';
    if (isLocalTest && !req.headers?.authorization && req.headers?.['x-user-id']) {
        return optionalAuth(req, res, next);
    }
    return authenticateJWT(req, res, next);
};

export function registerReferralRoutes(router) {
    router.get('/referrals/search', authenticateReferralJWT, clinics.searchDoctorsAndClinicsForReferral);
    router.post('/referrals', authenticateReferralJWT, referrals.createReferral);
    router.get('/referrals/my-referrals', authenticateReferralJWT, referrals.getMyReferrals);
    router.get('/referrals/doctor', authenticateReferralJWT, referrals.getDoctorReferrals);
    router.get('/referrals/clinic', authenticateReferralJWT, referrals.getClinicReferrals);
    router.get('/referrals/received', authenticateReferralJWT, referrals.getDoctorReferrals);
    router.get('/referrals/for-me', authenticateReferralJWT, referrals.getReferralsForReferredPatient);
    router.post('/referrals/check-patient', authenticateReferralJWT, referrals.checkPatientExists);
    router.get('/referrals/all', authenticateReferralJWT, enforceSubAdminPermissionIfAuthenticated('REFERRAL_VIEW', ['ASSIGNMENT_VIEW']), referrals.getAllReferralsAdmin);
    router.get('/referrals/analytics', authenticateReferralJWT, enforceSubAdminPermissionIfAuthenticated('REFERRAL_VIEW', ['REPORT_VIEW']), referrals.getAdminReferralAnalytics);
    router.get('/referrals/whatsapp-config-status', authenticateReferralJWT, referrals.getWhatsAppConfigStatus);
    router.get('/referrals/:referralId/attachments', authenticateJWT, records.getReferralAttachments);
    router.get('/referrals/:referralId', authenticateReferralJWT, referrals.getReferralById);
    router.patch('/referrals/:referralId/accept', authenticateReferralJWT, referrals.acceptReferral);
    router.patch('/referrals/:referralId/reject', authenticateReferralJWT, referrals.rejectReferral);
    router.patch('/referrals/:referralId/status', authenticateReferralJWT, referrals.updateReferralStatus);
    router.put('/referrals/:referralId/status', authenticateReferralJWT, referrals.updateReferralStatus);
    router.delete('/referrals/:referralId', authenticateReferralJWT, referrals.deleteReferral);
    router.post('/referrals/:referralId/notify-whatsapp', authenticateReferralJWT, referrals.notifyWhatsApp);
    router.get('/webhooks/whatsapp', referrals.verifyWhatsAppWebhook);
    router.post('/webhooks/whatsapp', referrals.handleWhatsAppWebhook);
}

// 13. MEDICAL SPECIALTIES & AI TRIAGE
export function registerSpecialtyRoutes(router) {
    router.get('/specialties/clinical-config', optionalAuth, cacheResponse('specialties'), specialties.getSpecialtyClinicalConfigEndpoint);
    router.get('/specialties', optionalAuth, cacheResponse('specialties'), specialties.getSpecialties);
    router.post('/triage/analyze', optionalAuth, specialties.analyzeAiTriage);
    router.get('/admin/specialties', authenticateJWT, requirePermission('DENTIST_VIEW', ['PATIENT_VIEW', 'ASSIGNMENT_VIEW']), cacheResponse('specialties'), specialties.getSpecialties);
    router.post('/specialties', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.createSpecialty);
    router.post('/admin/specialties', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.createSpecialty);
    router.put('/specialties/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.updateSpecialty);
    router.patch('/specialties/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.updateSpecialty);
    router.put('/admin/specialties/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.updateSpecialty);
    router.patch('/admin/specialties/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.updateSpecialty);
    router.patch('/specialties/:id/status', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.toggleSpecialtyStatus);
    router.patch('/admin/specialties/:id/status', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.toggleSpecialtyStatus);
    router.delete('/specialties/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.deleteSpecialty);
    router.delete('/admin/specialties/:id', authenticateJWT, requireMainAdmin, invalidateOnSuccess(['specialties']), specialties.deleteSpecialty);
    router.get('/admin/reports/specialties', authenticateJWT, requireMainAdmin, specialties.getSpecialtyAnalyticsReport);
}

// 14. INDIA LOCATIONS (GOOGLE PLACES + OSM NOMINATIM)
export function registerLocationRoutes(router) {
    router.get('/locations/autocomplete', optionalAuth, locations.autocompleteLocations);
    router.get('/locations/place-details', optionalAuth, locations.getPlaceDetails);
    router.get('/locations/reverse-geocode', optionalAuth, locations.reverseGeocodeLocation);
}

// 15. ADMIN METRICS, CALENDARS & DATA EXPORT
export function registerAdminRoutes(router) {
    router.get('/admin/dashboard-metrics', authenticateJWT, cacheResponse('admin_metrics'), adminDashboardMetrics.getAdminDashboardMetrics);
    router.get('/admin/activity-calendar/day', authenticateJWT, requirePermission('REPORT_VIEW', ['PATIENT_VIEW', 'APPOINTMENT_VIEW', 'REFERRAL_VIEW', 'ASSIGNMENT_VIEW']), adminActivityCalendar.getDailyActivitySummary);
    router.get('/admin/activity-calendar', authenticateJWT, requirePermission('REPORT_VIEW', ['PATIENT_VIEW', 'APPOINTMENT_VIEW', 'REFERRAL_VIEW', 'ASSIGNMENT_VIEW']), adminActivityCalendar.getMonthlyActivityCalendar);
    router.get('/admin/doctor-activity-calendar', authenticateJWT, requirePermission('DENTIST_VIEW', ['APPOINTMENT_VIEW']), doctorActivityCalendar.getDoctorActivityCalendar);
    router.get('/doctor-activity-calendar/admin', authenticateJWT, requirePermission('DENTIST_VIEW', ['APPOINTMENT_VIEW']), doctorActivityCalendar.getDoctorActivityCalendar);
    router.get('/admin/requests-referrals-calendar', authenticateJWT, requirePermission('PROBLEM_VIEW', ['ASSIGNMENT_VIEW', 'REFERRAL_VIEW']), requestsReferralsCalendar.getRequestsReferralsCalendar);
    router.get('/requests-referrals-calendar/admin', authenticateJWT, requirePermission('PROBLEM_VIEW', ['ASSIGNMENT_VIEW', 'REFERRAL_VIEW']), requestsReferralsCalendar.getRequestsReferralsCalendar);
    router.get('/admin/data-export/preview', authenticateJWT, requireMainAdmin, adminDataExport.getExportPreview);
    router.get('/admin/data-export/download', authenticateJWT, requireMainAdmin, adminDataExport.downloadExportFile);

    // Sponsored Ads Banner Management (Public active read + Main Admin CRUD)
    router.get('/ads', optionalAuth, sponsoredAds.getActiveAds);
    router.get('/admin/ads', authenticateJWT, requireMainAdmin, sponsoredAds.getAdminAds);
    router.post('/admin/ads', authenticateJWT, requireMainAdmin, sponsoredAds.createAdminAd);
    router.put('/admin/ads/:id', authenticateJWT, requireMainAdmin, sponsoredAds.updateAdminAd);
    router.patch('/admin/ads/:id', authenticateJWT, requireMainAdmin, sponsoredAds.updateAdminAd);
    router.delete('/admin/ads/:id', authenticateJWT, requireMainAdmin, sponsoredAds.deleteAdminAd);
}

// 16. HEALTH & OG BRAND PREVIEW
let _healthCache = null;
const HEALTH_TTL_OK_MS = 60_000;
const HEALTH_TTL_ERR_MS = 10_000;

export function registerHealthRoutes(router) {
    const handleHealth = async (req, res) => {
        const forceRefresh = String(req.query?.refresh || '').trim().toLowerCase() === 'true';
        const now = Date.now();
        let supabaseHealth;
        if (!forceRefresh && _healthCache && now < _healthCache.expiresAt) {
            supabaseHealth = _healthCache.value;
        } else {
            supabaseHealth = await checkSupabaseHealth();
            const ttl = supabaseHealth.status === 'connected' ? HEALTH_TTL_OK_MS : HEALTH_TTL_ERR_MS;
            _healthCache = { value: supabaseHealth, expiresAt: Date.now() + ttl };
        }

        const dbHealthy = supabaseHealth.status === 'connected';
        const payload = {
            status: dbHealthy ? 'healthy' : 'unhealthy',
            timestamp: new Date().toISOString(),
            version: '2.0.0-edge',
            runtime: typeof Deno !== 'undefined' ? 'supabase-edge-deno' : 'node-edge-compat',
            services: {
                database: {
                    engine: 'PostgreSQL (Supabase)',
                    status: dbHealthy || isPostgresConnected() ? 'connected' : 'disconnected',
                },
                supabase: supabaseHealth,
            },
        };
        return res.status(dbHealthy ? 200 : 503).json(payload);
    };

    router.get('/health', handleHealth);
    router.get('/', handleHealth);

    router.get('/gs-health', (req, res) => {
        const supabaseUrl = String(process.env.SUPABASE_URL || 'https://wskeaqayzyyuvuupeiis.supabase.co').replace(/\/+$/, '');
        const logoUrl = `${supabaseUrl}/storage/v1/object/public/dentaguru-storage/assets/gs-health-logo.png`;
        res.set('Content-Type', 'text/html; charset=utf-8');
        res.set('Cache-Control', 'public, max-age=3600');
        return res.status(200).send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <title>GS HEALTH — Multi-Specialty Healthcare Platform</title>
  <meta property="og:title" content="GS HEALTH — Multi-Specialty Healthcare" />
  <meta property="og:description" content="Trusted appointments, referrals, and health records across specialties." />
  <meta property="og:image" content="${logoUrl}" />
  <meta property="og:type" content="website" />
</head>
<body style="font-family:sans-serif;text-align:center;padding:40px;color:#012A58">
  <h1>GS HEALTH</h1>
  <p>Multi-Specialty Healthcare Platform</p>
</body>
</html>`);
    });
}

// UNIFIED ALL-ROUTES REGISTRAR (for `api` gateway Edge Function)
export function registerAllRoutes(router) {
    attachAdminMetricsInvalidator(router);
    registerAuthRoutes(router);
    registerProblemRequestRoutes(router);
    registerDistrictRoutes(router);
    registerAssignmentRoutes(router);
    registerVerificationRoutes(router);
    registerAppointmentRoutes(router);
    registerAvailabilityRoutes(router);
    registerClinicRoutes(router);
    registerUploadRoutes(router);
    registerChatRoutes(router);
    registerRecordRoutes(router);
    registerReferralRoutes(router);
    registerSpecialtyRoutes(router);
    registerLocationRoutes(router);
    registerAdminRoutes(router);
    registerHealthRoutes(router);
}
