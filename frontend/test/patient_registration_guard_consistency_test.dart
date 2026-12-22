import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/constants/patient_profile_requirements.dart';
import 'package:dentaguru/core/routes/app_router.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/app_badge_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/core/utils/patient_registration_guard.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_clinics_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_profile_completion_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/book_visit_flow_dialog.dart';

void _installDefaultMocks() {
  AppBadgeService().debugNativeUpdateOverride = (_) async {};
  AppBadgeService().debugCancelAllNotificationsOverride = () async {};
  ApiService.debugFetchCurrentPatientProfileOverride =
      ({String? patientId}) async => null;
  ApiService.debugFetchAppointmentsOverride =
      ({String? patientId, String? dentistId}) async => [];
  ApiService.debugAdminAppointmentsOverride = () async => [];
  ApiService.debugFetchNotificationsOverride =
      ({String? role, String? userId}) async => [];
  ApiService.debugFetchDoctorLanguagesOverride =
      ({bool includeUnavailable = false}) async => ['English', 'Hindi'];
  ApiService.debugFetchDentistsOverride = ({
    String? state,
    String? city,
    String? pincode,
    String? specialty,
    String? availability,
    String? language,
    List<String>? languages,
    String? search,
    bool includeUnavailable = false,
  }) async =>
      [];
  ApiService.debugFetchClinicsOverride = () async => [];
  ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async => [];
  ApiService.debugFetchClinicReferralsOverride =
      ({String? clinicId, String? clinicName}) async => [];
  ApiService.debugFetchConversationsOverride = () async => [];
}

void _clearAllMocks() {
  AppBadgeService().debugNativeUpdateOverride = null;
  AppBadgeService().debugCancelAllNotificationsOverride = null;
  ApiService.debugRequestOtpOverride = null;
  ApiService.debugVerifyOtpOverride = null;
  ApiService.debugLoginOverride = null;
  ApiService.debugFetchCurrentPatientProfileOverride = null;
  ApiService.debugUpdatePatientProfileOverride = null;
  ApiService.debugFetchAppointmentsOverride = null;
  ApiService.debugAdminAppointmentsOverride = null;
  ApiService.debugFetchNotificationsOverride = null;
  ApiService.debugFetchDoctorLanguagesOverride = null;
  ApiService.debugFetchDentistsOverride = null;
  ApiService.debugFetchClinicsOverride = null;
  ApiService.debugFetchDoctorReferralsOverride = null;
  ApiService.debugFetchClinicReferralsOverride = null;
  ApiService.debugFetchConversationsOverride = null;
  PatientProfileCompletionScreen.debugPickImageOverride = null;
  PatientRegistrationGuard.resetOpenLockForTesting();
  PatientProfileRequirementsConfig.resetDefaults();
}

Future<void> _pumpFrames(
  WidgetTester tester, {
  int count = 4,
  int ms = 200,
}) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(Duration(milliseconds: ms));
  }
}

Future<void> _performOtpLogin(
  WidgetTester tester, {
  required String phone,
  required String otp,
  required Map<String, dynamic> verifyResponse,
}) async {
  ApiService.debugRequestOtpOverride =
      ({required String phone, String email = ''}) async => {
            'success': true,
            'message': 'OTP ready',
            'otp': otp,
            'deliveryMode': 'on_screen',
            'isAdmin': false,
          };
  ApiService.debugVerifyOtpOverride = ({
    required String phone,
    String email = '',
    required String code,
  }) async =>
      verifyResponse;

  appRouter.go('/login');
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp.router(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        routerConfig: appRouter,
      ),
    ),
  );
  await _pumpFrames(tester);

  await tester.enterText(find.byType(TextFormField).first, phone);
  await tester.tap(find.text('Send code'));
  await _pumpFrames(tester);

  final otpFields = find.byType(TextFormField);
  expect(otpFields, findsNWidgets(6));
  for (int i = 0; i < 6; i++) {
    await tester.enterText(otpFields.at(i), otp[i]);
    await tester.pump();
  }
  await _pumpFrames(tester);

  final verifyBtn = find.widgetWithText(ElevatedButton, 'Verify & continue');
  if (verifyBtn.evaluate().isNotEmpty) {
    await tester.ensureVisible(verifyBtn);
    await tester.tap(verifyBtn);
    await _pumpFrames(tester, count: 6);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    _installDefaultMocks();
    PatientRegistrationGuard.resetOpenLockForTesting();
    PatientProfileRequirementsConfig.resetDefaults();
    await SessionService().clearSession(notifyBackend: false);
    await PatientProblemService().clearAllData();
    appRouter.go('/login');
  });

  tearDown(() async {
    _clearAllMocks();
    await SessionService().clearSession(notifyBackend: false);
    await PatientProblemService().clearAllData();
  });

  group('GS HEALTH – Consistent New Patient Registration Guard (Race, Error & Repeat Suite)', () {
    testWidgets(
      'Repeated New Patient OTP Logins (3 runs, including after prior patient medical records/referrals): immediate clicks ALWAYS open Registration Form',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Seed residual history from a previous existing patient account (reproduces cross-account cache bleed bug!)
        final svc = PatientProblemService();
        svc.addMedicalRecord({
          'id': 'rec-anu-1',
          'patientId': 'old-patient-anu',
          'title': 'Anu Prescription',
          'type': 'Prescription',
          'notes': 'Old patient record that must never leak to new patient',
        });
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) async => {
                  'id': patientId,
                  'name': 'Patient',
                  'phone': '9000111221',
                  'email': 'user_9000111221@dentaguru.internal',
                  'isProfileComplete': false,
                  'device_token': '{"profileCompleted":false}',
                };

        // --- RUN 1: New Patient OTP login -> immediately click Book Consultation ---
        await _performOtpLogin(
          tester,
          phone: '9000111221',
          otp: '111222',
          verifyResponse: {
            'success': true,
            'isNewPatient': true,
            'accessToken': 'jwt-new-r1',
            'user': {
              'id': 'pat-new-run1',
              'name': 'Patient',
              'phone': '9000111221',
              'email': 'user_9000111221@dentaguru.internal',
              'role': 'Patient',
              'isProfileComplete': false,
            },
          },
        );
        expect(find.byType(PatientDashboardScreen), findsOneWidget);
        expect(
          svc.patientRegistrationStatus,
          equals(PatientRegistrationStatus.incomplete),
        );
        expect(
          svc.hasOwnOperationalPatientHistory(patientId: 'pat-new-run1'),
          isFalse,
        );

        await tester.tap(find.text('Book Consultation'));
        await _pumpFrames(tester);
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);
        expect(find.byType(BookVisitFlowDialog), findsNothing);

        // Logout and simulate Run 2 immediately
        await SessionService().clearSession(notifyBackend: false);

        // --- RUN 2: New Patient OTP login -> immediately click Refer a Friend ---
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) async => {
                  'id': patientId,
                  'name': 'Patient',
                  'phone': '9000111222',
                  'email': 'user_9000111222@dentaguru.internal',
                  'isProfileComplete': false,
                };
        await _performOtpLogin(
          tester,
          phone: '9000111222',
          otp: '222333',
          verifyResponse: {
            'success': true,
            'isNewPatient': true,
            'accessToken': 'jwt-new-r2',
            'user': {
              'id': 'pat-new-run2',
              'name': 'Patient',
              'phone': '9000111222',
              'email': 'user_9000111222@dentaguru.internal',
              'role': 'Patient',
              'isProfileComplete': false,
            },
          },
        );
        expect(find.byType(PatientDashboardScreen), findsOneWidget);

        final referBtn = find.text('Refer a Friend').first;
        await tester.ensureVisible(referBtn);
        await tester.tap(referBtn);
        await _pumpFrames(tester);
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);
        expect(find.byType(ReferAFriendScreen), findsNothing);

        await SessionService().clearSession(notifyBackend: false);

        // --- RUN 3: Returning incomplete stub (no isNewPatient flag!) -> Favourite Doctors, Favourite Clinics, Prescriptions, Diagnostics ---
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) async => {
                  'id': patientId,
                  'name': 'Patient',
                  'phone': '9000111223',
                  'email': 'user_9000111223@dentaguru.internal',
                  'isProfileComplete': false,
                  'device_token': '{"profileCompleted":false}',
                };
        await _performOtpLogin(
          tester,
          phone: '9000111223',
          otp: '333444',
          verifyResponse: {
            'success': true,
            // Intentionally omit isNewPatient (reproduces 2nd login for incomplete stub!)
            'accessToken': 'jwt-new-r3',
            'user': {
              'id': 'pat-new-run3',
              'name': 'Patient',
              'phone': '9000111223',
              'email': 'user_9000111223@dentaguru.internal',
              'role': 'Patient',
              'isProfileComplete': false,
            },
          },
        );
        expect(find.byType(PatientDashboardScreen), findsOneWidget);

        for (final entry in <MapEntry<String, Finder>>[
          MapEntry(
            'Favourite Doctors',
            find.byKey(const Key('home_my_favourite_doctors_option')),
          ),
          MapEntry(
            'Favourite Clinics',
            find.byKey(const Key('home_my_favourite_clinics_option')),
          ),
          MapEntry(
            'Online Consultation',
            find.byKey(const Key('patient_select_online_consultation_card')),
          ),
          MapEntry(
            'Prescriptions',
            find.byKey(const Key('dashboard_prescriptions_quick_card')),
          ),
          MapEntry(
            'Diagnostics',
            find.byKey(const Key('dashboard_diagnostics_quick_card')),
          ),
        ]) {
          await tester.ensureVisible(entry.value);
          await tester.tap(entry.value);
          await _pumpFrames(tester);
          expect(
            find.byType(PatientProfileCompletionScreen),
            findsOneWidget,
            reason: '${entry.key} must open Registration Form on 2nd login stub',
          );
          await tester
              .tap(find.byKey(const Key('profile_completion_back_button')));
          await _pumpFrames(tester);
          expect(find.byType(PatientProfileCompletionScreen), findsNothing);
        }
      },
    );

    testWidgets(
      'Slow Network & Rapid Clicking While Loading: guard waits for single-flight verification, opens ONLY ONE Registration Form, and stale out-of-order response cannot overwrite completion',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const uid = 'pat-slow-race-1';
        await SessionService().saveSession(
          token: 'jwt-slow-1',
          role: 'Patient',
          userId: uid,
          phone: '9000222331',
          email: 'user_9000222331@dentaguru.internal',
          name: 'Patient',
          metadata: const {'isProfileComplete': false},
        );
        final svc = PatientProblemService();
        svc.currentPatient = PatientProfile(
          id: uid,
          name: 'Patient',
          phone: '9000222331',
          email: 'user_9000222331@dentaguru.internal',
        );
        svc.beginPatientRegistrationSession(
          userId: uid,
          initialStatus: PatientRegistrationStatus.loading,
        );

        int profileFetchCalls = 0;
        final slowProfileCompleter = Completer<Map<String, dynamic>?>();
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) {
          profileFetchCalls++;
          return slowProfileCompleter.future;
        };

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(key: ValueKey('slow_net_dash')),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // While profile verification is STILL LOADING, rapidly tap 3 different protected features!
        await tester.tap(find.text('Book Consultation'));
        await tester.pump(const Duration(milliseconds: 20));
        await tester.tap(
          find.byKey(const Key('patient_select_online_consultation_card')),
        );
        await tester.pump(const Duration(milliseconds: 20));
        await tester.tap(
          find.byKey(const Key('patient_notifications_bell_button')),
        );
        await tester.pump(const Duration(milliseconds: 20));

        // Nothing bypassed while loading!
        expect(find.byType(BookVisitFlowDialog), findsNothing);
        expect(find.byType(FindDoctorsScreen), findsNothing);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
        // Single-flight deduplication: only ONE API request was issued!
        expect(profileFetchCalls, equals(1));

        // Now slow backend responds with incomplete stub profile
        slowProfileCompleter.complete({
          'id': uid,
          'name': 'Patient',
          'phone': '9000222331',
          'email': 'user_9000222331@dentaguru.internal',
          'isProfileComplete': false,
        });
        await _pumpFrames(tester, count: 5);

        // Exactly ONE Registration Form opens (no duplicate stack!)
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);
        expect(find.byType(BookVisitFlowDialog), findsNothing);

        // Now test out-of-order stale response protection during registration completion!
        final stalePreComplete = Completer<Map<String, dynamic>?>();
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) => stalePreComplete.future;
        // Start an older sync before completion
        final olderSyncFuture =
            svc.syncCurrentPatientProfileFromApi(forceRefresh: true);

        ApiService.debugUpdatePatientProfileOverride = ({
          required String patientId,
          String? pincode,
          String? age,
          String? gender,
          String? profilePhoto,
          String? name,
          String? city,
          bool completeProfile = true,
        }) async =>
            {
              'success': true,
              'user': {
                'id': patientId,
                'name': name ?? 'Asha Rao',
                'gender': gender,
                'isProfileComplete': true,
                'profileCompleted': true,
              },
            };

        await tester.enterText(
          find.byKey(const Key('profile_completion_name_field')),
          'Asha Rao',
        );
        final femaleChip =
            find.byKey(const Key('profile_completion_gender_Female'));
        await tester.ensureVisible(femaleChip);
        await tester.tap(femaleChip);
        await _pumpFrames(tester);
        final submitBtn =
            find.byKey(const Key('profile_completion_submit_button'));
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await _pumpFrames(tester, count: 6);

        expect(
          svc.patientRegistrationStatus,
          equals(PatientRegistrationStatus.registered),
        );
        expect(find.byType(BookVisitFlowDialog), findsOneWidget);

        // Now resolve the STALE pre-completion response with incomplete profile!
        stalePreComplete.complete({
          'id': uid,
          'name': 'Patient',
          'phone': '9000222331',
          'email': 'user_9000222331@dentaguru.internal',
          'isProfileComplete': false,
          'device_token': '{"profileCompleted":false}',
        });
        await olderSyncFuture;
        await _pumpFrames(tester);

        // Monotonic epoch MUST discard stale response: patient stays registered!
        expect(
          svc.patientRegistrationStatus,
          equals(PatientRegistrationStatus.registered),
        );
        expect(
          SessionService().currentSession?.metadata['profileCompleted'],
          isTrue,
        );
      },
    );

    testWidgets(
      'Error Handling: profile verification API failure sets error state, NEVER bypasses guard, shows Retry dialog, and recovers on Retry',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const uid = 'pat-err-retry-1';
        await SessionService().saveSession(
          token: 'jwt-err-1',
          role: 'Patient',
          userId: uid,
          phone: '9000333441',
          email: 'user_9000333441@dentaguru.internal',
          name: 'Patient',
          metadata: const {'isProfileComplete': false},
        );
        final svc = PatientProblemService();
        svc.currentPatient = PatientProfile(
          id: uid,
          name: 'Patient',
          phone: '9000333441',
          email: 'user_9000333441@dentaguru.internal',
        );
        svc.beginPatientRegistrationSession(
          userId: uid,
          initialStatus: PatientRegistrationStatus.loading,
        );

        bool failApi = true;
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) async {
          if (failApi) {
            return {
              '_error': true,
              'message': 'Server unreachable. Unable to verify registration.',
            };
          }
          return {
            'id': uid,
            'name': 'Patient',
            'phone': '9000333441',
            'email': 'user_9000333441@dentaguru.internal',
            'isProfileComplete': false,
          };
        };

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(key: ValueKey('err_retry_dash')),
            ),
          ),
        );
        await _pumpFrames(tester);

        expect(
          svc.patientRegistrationStatus,
          equals(PatientRegistrationStatus.error),
        );

        // Tap Book Consultation while in error state -> MUST show Retry dialog, NOT bypass!
        await tester.tap(find.text('Book Consultation'));
        await _pumpFrames(tester);

        expect(
          find.byKey(const Key('patient_registration_verify_error_dialog')),
          findsOneWidget,
        );
        expect(find.byType(BookVisitFlowDialog), findsNothing);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);

        // Now network recovers -> tap Retry -> automatically opens Registration Form!
        failApi = false;
        await tester.tap(find.byKey(const Key('patient_registration_retry_btn')));
        await _pumpFrames(tester, count: 5);

        expect(
          svc.patientRegistrationStatus,
          equals(PatientRegistrationStatus.incomplete),
        );
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);
        expect(find.byType(BookVisitFlowDialog), findsNothing);
      },
    );

    testWidgets(
      'Existing Registered Patient Protection: immediate clicks after OTP login NEVER open Registration Form even if profile API is slow or fails, and data stays intact',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Simulate profile API failing after OTP login for an existing registered patient
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) async => {
                  '_error': true,
                  'message': 'Temporary network blip',
                };

        await _performOtpLogin(
          tester,
          phone: '9848055566',
          otp: '777888',
          verifyResponse: {
            'success': true,
            'accessToken': 'jwt-existing-1',
            'user': {
              'id': 'pat-existing-real-1',
              'name': 'Anu Sri',
              'phone': '9848055566',
              'email': 'anu@example.com',
              'role': 'Patient',
              'city': 'Hyderabad',
              'gender': '', // optional/legacy missing field
              'isProfileComplete': false,
            },
          },
        );

        expect(find.byType(PatientDashboardScreen), findsOneWidget);
        expect(
          PatientProblemService().patientRegistrationStatus,
          equals(PatientRegistrationStatus.registered),
        );

        // Immediately tap Online Consultation -> opens FindDoctorsScreen directly
        final onlineCard =
            find.byKey(const Key('patient_select_online_consultation_card'));
        await tester.ensureVisible(onlineCard);
        await tester.tap(onlineCard);
        await _pumpFrames(tester);
        expect(find.byType(FindDoctorsScreen), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
        Navigator.of(tester.element(find.byType(FindDoctorsScreen))).pop();
        await _pumpFrames(tester);

        // Immediately tap Favourite Doctors -> opens directly
        final favDocs =
            find.byKey(const Key('home_my_favourite_doctors_option'));
        await tester.ensureVisible(favDocs);
        await tester.tap(favDocs);
        await _pumpFrames(tester);
        expect(find.byType(MyFavouriteDoctorsScreen), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
        Navigator.of(tester.element(find.byType(MyFavouriteDoctorsScreen)))
            .pop();
        await _pumpFrames(tester);

        // Immediately tap Favourite Clinics -> opens directly
        final favClinics =
            find.byKey(const Key('home_my_favourite_clinics_option'));
        await tester.ensureVisible(favClinics);
        await tester.tap(favClinics);
        await _pumpFrames(tester);
        expect(find.byType(MyFavouriteClinicsScreen), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
        Navigator.of(tester.element(find.byType(MyFavouriteClinicsScreen)))
            .pop();
        await _pumpFrames(tester);

        // Immediately tap Book Consultation FAB -> opens BookVisitFlowDialog directly
        await tester.tap(find.text('Book Consultation'));
        await _pumpFrames(tester);
        expect(find.byType(BookVisitFlowDialog), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
        expect(PatientProblemService().currentPatient.name, equals('Anu Sri'));
        expect(
          PatientProblemService().currentPatient.id,
          equals('pat-existing-real-1'),
        );
      },
    );

    testWidgets(
      'App Restart Persistence: incomplete new patient remains incomplete across restart; completed patient stays registered across restart',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const uid = 'pat-restart-persist-1';
        await SessionService().saveSession(
          token: 'jwt-restart-1',
          role: 'Patient',
          userId: uid,
          phone: '9000444551',
          email: 'user_9000444551@dentaguru.internal',
          name: 'Patient',
          metadata: const {
            'isNewPatient': true,
            'profileCompleted': false,
            'requiresProfileCompletion': true,
          },
        );

        // Cold restart BEFORE completion
        SessionService().resetInMemoryCacheForTest();
        await PatientProblemService().clearPatientSessionCache();
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) async => {
                  'id': uid,
                  'name': 'Patient',
                  'phone': '9000444551',
                  'email': 'user_9000444551@dentaguru.internal',
                  'isProfileComplete': false,
                };
        await tester.runAsync(() => SessionService().restoreAppSession());

        expect(
          PatientProblemService().patientRegistrationStatus,
          equals(PatientRegistrationStatus.incomplete),
        );

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(key: ValueKey('restart_incomplete')),
            ),
          ),
        );
        await _pumpFrames(tester);

        await tester.tap(find.text('Book Consultation'));
        await _pumpFrames(tester);
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);

        // Complete registration
        ApiService.debugUpdatePatientProfileOverride = ({
          required String patientId,
          String? pincode,
          String? age,
          String? gender,
          String? profilePhoto,
          String? name,
          String? city,
          bool completeProfile = true,
        }) async =>
            {
              'success': true,
              'user': {
                'id': patientId,
                'name': name ?? 'Vikram Rao',
                'gender': gender,
                'isProfileComplete': true,
                'profileCompleted': true,
              },
            };
        ApiService.debugFetchCurrentPatientProfileOverride =
            ({String? patientId}) async => {
                  'id': uid,
                  'name': 'Vikram Rao',
                  'phone': '9000444551',
                  'gender': 'Male',
                  'isProfileComplete': true,
                  'profileCompleted': true,
                };

        await tester.enterText(
          find.byKey(const Key('profile_completion_name_field')),
          'Vikram Rao',
        );
        final maleChip = find.byKey(const Key('profile_completion_gender_Male'));
        await tester.ensureVisible(maleChip);
        await tester.tap(maleChip);
        await _pumpFrames(tester);
        final submitBtn =
            find.byKey(const Key('profile_completion_submit_button'));
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await _pumpFrames(tester, count: 6);
        expect(find.byType(BookVisitFlowDialog), findsOneWidget);

        // Cold restart AFTER completion
        SessionService().resetInMemoryCacheForTest();
        await PatientProblemService().clearPatientSessionCache();
        await tester.runAsync(() => SessionService().restoreAppSession());

        expect(
          PatientProblemService().patientRegistrationStatus,
          equals(PatientRegistrationStatus.registered),
        );

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(key: ValueKey('restart_completed')),
            ),
          ),
        );
        await _pumpFrames(tester);

        await tester.tap(find.text('Book Consultation'));
        await _pumpFrames(tester);
        expect(find.byType(BookVisitFlowDialog), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
      },
    );
  });
}
