import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../models/user_session.dart';
import '../services/session_service.dart';
import '../services/patient_problem_service.dart';
import '../utils/patient_registration_guard.dart';
import '../widgets/session_gate_screen.dart';
import '../../features/patient/presentation/screens/patient_dashboard.dart';
import '../../features/patient/presentation/screens/patient_profile_completion_screen.dart';
import '../../features/patient/presentation/screens/find_doctors_screen.dart';
import '../../features/patient/presentation/screens/talk_to_dentist_now_screen.dart';
import '../../features/patient/presentation/screens/ai_triage_screen.dart';
import '../../features/dentist/presentation/screens/dentist_timeline.dart';
import '../../features/dentist/presentation/screens/doctor_patient_record_screen.dart';
import '../../features/dentist/presentation/screens/doctor_profile_screen.dart';
import '../../features/clinic/presentation/screens/clinic_dashboard.dart';
import '../../features/clinic/presentation/screens/clinic_profile_screen.dart';
import '../../features/admin/presentation/screens/admin_dashboard.dart';
import '../../features/admin/presentation/screens/admin_profile_screen.dart';
import '../../features/admin/presentation/screens/admin_referrals_screen.dart';
import '../../features/admin/presentation/screens/sub_admin_dashboard.dart';
import '../../features/auth/presentation/screens/auth_screen.dart';

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AuthScreen(initialTab: 1);
  }
}

const Set<String> kProtectedAppRoutes = {
  '/patient',
  '/patient/find-doctors',
  '/patient/talk-to-dentist',
  '/patient/ai-triage',
  '/patient/complete-profile',
  '/dentist',
  '/dentist/patient-record',
  '/dentist/profile',
  '/clinic',
  '/clinic/profile',
  '/admin',
  '/admin/profile',
  '/admin/referrals',
  '/sub-admin',
};

const Set<String> kPatientServiceRoutes = {
  '/patient/find-doctors',
  '/patient/talk-to-dentist',
  '/patient/ai-triage',
};

/// Evaluates whether [path] should redirect for the given [session].
/// Fail-closed: unauthenticated or expired sessions are sent to `/login`,
/// and unauthorized roles are redirected back to their own `session.targetRoute`.
@visibleForTesting
String? evaluateRouteRedirect({
  required String path,
  required UserSession? session,
  String? fullUriString,
  bool isPatientProfileComplete = true,
  bool hasExistingPatientHistory = false,
}) {
  if (!kProtectedAppRoutes.contains(path)) {
    return null;
  }

  if (session == null || session.isExpired || session.token.trim().isEmpty) {
    return '/login';
  }

  final expectedRoute = session.targetRoute;
  final userRole = session.role.trim().toLowerCase();
  final isMainAdmin = userRole == 'admin' ||
      userRole == 'main_admin' ||
      userRole == 'mainadmin' ||
      userRole == 'primaryadmin' ||
      userRole == 'primary_admin' ||
      userRole == 'superadmin' ||
      userRole == 'super_admin';
  final isSubAdmin = userRole == 'sub-admin' ||
      userRole == 'subadmin' ||
      userRole == 'sub_admin' ||
      userRole == 'coordinator' ||
      userRole == 'district_coordinator';
  final isDoctor = userRole == 'dentist' || userRole == 'doctor';
  final isClinic = userRole == 'clinic' ||
      userRole == 'clinic_admin' ||
      userRole == 'clinic_manager' ||
      userRole == 'clinicmanager';
  final isPatient = userRole == 'patient';

  // Doctor routes (strictly Doctor/Dentist, plus Main Admin inspecting /dentist)
  if (path == '/dentist' || path == '/dentist/patient-record' || path == '/dentist/profile') {
    if (isDoctor) return null;
    if (isMainAdmin && path == '/dentist') return null;
    return expectedRoute;
  }

  // Clinic routes (strictly Clinic, plus Main Admin inspecting /clinic)
  if (path == '/clinic' || path == '/clinic/profile') {
    if (isClinic) return null;
    if (isMainAdmin && path == '/clinic') return null;
    return expectedRoute;
  }

  // Admin routes
  if (path == '/admin' || path == '/admin/profile') {
    if (isMainAdmin) return null;
    return expectedRoute;
  }
  if (path == '/admin/referrals') {
    if (isMainAdmin || isSubAdmin) return null;
    return expectedRoute;
  }
  if (path == '/sub-admin') {
    if (isSubAdmin || isMainAdmin) return null;
    return expectedRoute;
  }

  // Patient routes (Patient, plus Main Admin inspecting /patient; Sub-Admins stay on /sub-admin)
  if (path == '/patient' || kPatientServiceRoutes.contains(path) || path == '/patient/complete-profile') {
    if (isMainAdmin) return null;
    if (isPatient) {
      if (kPatientServiceRoutes.contains(path) &&
          !isPatientProfileComplete &&
          !hasExistingPatientHistory) {
        final nextUri = Uri.encodeComponent(fullUriString ?? path);
        final title = path == '/patient/find-doctors'
            ? 'Find Doctors'
            : (path == '/patient/talk-to-dentist' ? 'Talk to a Doctor' : 'AI Health Triage');
        return '/patient/complete-profile?next=$nextUri&service=${Uri.encodeComponent(title)}';
      }
      return null;
    }
    return expectedRoute;
  }

  if (path != expectedRoute) {
    return expectedRoute;
  }
  return null;
}

// Router Configurations with Persistent Session Resolution Gate
final GoRouter appRouter = GoRouter(
  initialLocation: '/',
  redirect: (context, state) async {
    final path = state.uri.path;
    if (!kProtectedAppRoutes.contains(path)) {
      return null;
    }

    var session = SessionService().currentSession;
    session ??= await SessionService().restoreAppSession();

    final patientService = PatientProblemService();
    final activePatientId = (session?.userId ?? patientService.currentPatient.id).trim();
    final hasOperationalHistory = PatientRegistrationGuard.hasOperationalPatientHistory(
      patientService,
      patientId: activePatientId,
    );
    bool isRegistered = true;
    if (kPatientServiceRoutes.contains(path) &&
        session != null &&
        session.role.trim().toLowerCase() == 'patient') {
      final verifiedStatus = await PatientRegistrationGuard.resolveVerifiedStatus(
        patientService: patientService,
        hasOperationalHistoryOverride: hasOperationalHistory,
      );
      isRegistered = verifiedStatus == PatientRegistrationStatus.registered;
    } else {
      final hasFavouriteHistory =
          PatientRegistrationGuard.hasFavouritePatientHistory(patientService);
      isRegistered = PatientRegistrationGuard.isRegisteredPatient(
        patient: patientService.currentPatient,
        session: session,
        hasOperationalHistory: hasOperationalHistory,
        hasFavouriteHistory: hasFavouriteHistory,
        verifiedStatus: patientService.patientRegistrationUserId == activePatientId
            ? patientService.patientRegistrationStatus
            : null,
      );
    }

    return evaluateRouteRedirect(
      path: path,
      session: session,
      fullUriString: state.uri.toString(),
      isPatientProfileComplete: isRegistered,
      hasExistingPatientHistory: hasOperationalHistory,
    );
  },
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) => const SessionGateScreen(),
    ),
    GoRoute(
      path: '/login',
      builder: (context, state) {
        final role = state.uri.queryParameters['role'];
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '1') ?? 1;
        return AuthScreen(initialRole: role, initialTab: tab);
      },
    ),
    GoRoute(
      path: '/register',
      builder: (context, state) {
        final role = state.uri.queryParameters['role'];
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
        return AuthScreen(initialRole: role, initialTab: tab);
      },
    ),
    GoRoute(
      path: '/admin-login',
      builder: (context, state) => const AuthScreen(initialTab: 1),
    ),
    GoRoute(
      path: '/admin/auth',
      builder: (context, state) => const AuthScreen(initialTab: 1),
    ),
    GoRoute(
      path: '/auth',
      builder: (context, state) {
        final role = state.uri.queryParameters['role'];
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '1') ?? 1;
        return AuthScreen(initialRole: role, initialTab: tab);
      },
    ),
    GoRoute(
      path: '/patient',
      builder: (context, state) {
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
        final openBookingDoctorId = state.uri.queryParameters['openBookingDoctorId'];
        final bookingDate = state.uri.queryParameters['bookingDate'];
        final bookingSlot = state.uri.queryParameters['bookingSlot'];
        final bookingMode = state.uri.queryParameters['bookingMode'];
        final openSection = state.uri.queryParameters['openSection'];
        final notificationId = state.uri.queryParameters['notificationId'];
        return PatientDashboardScreen(
          initialTabIndex: tab,
          openBookingDoctorId: openBookingDoctorId,
          initialBookingDate: bookingDate,
          initialBookingSlot: bookingSlot,
          initialBookingMode: bookingMode,
          initialOpenSection: openSection,
          initialNotificationId: notificationId,
        );
      },
    ),
    GoRoute(
      path: '/patient/complete-profile',
      builder: (context, state) {
        final nextRaw = state.uri.queryParameters['next'];
        final serviceTitle = state.uri.queryParameters['service'];
        return PatientProfileCompletionScreen(
          serviceTitle: serviceTitle,
          onCompleted: () {
            if (nextRaw != null && nextRaw.isNotEmpty) {
              context.go(Uri.decodeComponent(nextRaw));
            } else {
              context.go('/patient');
            }
          },
        );
      },
    ),
    GoRoute(
      path: '/patient/find-doctors',
      builder: (context, state) => const FindDoctorsScreen(),
    ),
    GoRoute(
      path: '/patient/talk-to-dentist',
      builder: (context, state) => const TalkToDentistNowScreen(),
    ),
    GoRoute(
      path: '/patient/ai-triage',
      builder: (context, state) {
        final initialSymptom = state.uri.queryParameters['symptom'];
        return AiTriageScreen(initialSymptom: initialSymptom);
      },
    ),
    GoRoute(
      path: '/dentist',
      builder: (context, state) {
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
        final openSection = state.uri.queryParameters['openSection'];
        final referralId = state.uri.queryParameters['referralId'];
        return DentistTimelineScreen(
          initialTabIndex: tab,
          initialOpenSection: openSection,
          initialReferralId: referralId,
        );
      },
    ),
    GoRoute(
      path: '/dentist/patient-record',
      builder: (context, state) {
        final patient = state.extra is PatientProfile
            ? state.extra as PatientProfile
            : PatientProblemService().currentPatient;
        return DoctorPatientRecordScreen(patient: patient);
      },
    ),
    GoRoute(
      path: '/dentist/profile',
      builder: (context, state) => const DoctorProfileScreen(),
    ),
    GoRoute(
      path: '/clinic',
      builder: (context, state) {
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
        final openSection = state.uri.queryParameters['openSection'];
        return ClinicDashboardScreen(
          initialTab: tab,
          initialOpenSection: openSection,
        );
      },
    ),
    GoRoute(
      path: '/clinic/profile',
      builder: (context, state) => const ClinicProfileScreen(),
    ),
    GoRoute(
      path: '/admin',
      builder: (context, state) {
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
        final openSection = state.uri.queryParameters['openSection'];
        return AdminDashboardScreen(
          initialTab: tab,
          initialOpenSection: openSection,
        );
      },
    ),
    GoRoute(
      path: '/admin/profile',
      builder: (context, state) => const AdminProfileScreen(),
    ),
    GoRoute(
      path: '/admin/referrals',
      builder: (context, state) => const AdminReferralsScreen(),
    ),
    GoRoute(
      path: '/sub-admin',
      builder: (context, state) {
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
        final openSection = state.uri.queryParameters['openSection'];
        return SubAdminDashboardScreen(
          initialTab: tab,
          initialOpenSection: openSection,
        );
      },
    ),
  ],
);
