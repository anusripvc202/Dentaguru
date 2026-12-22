import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/constants/patient_profile_requirements.dart';
import 'package:dentaguru/core/models/user_session.dart';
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

void _installDefaultNoNetworkOverrides() {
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

void _clearAllOverrides() {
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

Future<void> _seedNewStubPatientSession({
  String userId = 'pat-new-stub-1001',
  String phone = '9988776601',
}) async {
  await SessionService().saveSession(
    token: 'jwt-$userId',
    refreshToken: 'refresh-$userId',
    role: 'Patient',
    userId: userId,
    phone: phone,
    email: 'user_$phone@dentaguru.internal',
    name: 'Patient',
    metadata: const {
      'isNewPatient': true,
      'profileCompleted': false,
      'requiresProfileCompletion': true,
      'age': '',
      'gender': '',
      'pincode': '',
      'city': '',
    },
  );
  PatientProblemService().currentPatient = PatientProfile(
    id: userId,
    name: 'Patient',
    phone: phone,
    email: 'user_$phone@dentaguru.internal',
    age: '',
    gender: '',
    pincode: '',
    city: '',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    _installDefaultNoNetworkOverrides();
    PatientRegistrationGuard.resetOpenLockForTesting();
    PatientProfileRequirementsConfig.resetDefaults();
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
    appRouter.go('/login');
  });

  tearDown(() async {
    _clearAllOverrides();
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  group('GS HEALTH – New Patient OTP Login & Mandatory Registration Flow', () {
    testWidgets(
      'Scenario 1: New Patient OTP login opens Dashboard, tapping Online Consultation triggers Registration Form with verified mobile, and completion unlocks feature',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        ApiService.debugRequestOtpOverride =
            ({required String phone, String email = ''}) async => {
                  'success': true,
                  'message': 'OTP generated',
                  'otp': '123456',
                  'deliveryMode': 'on_screen',
                  'isAdmin': false,
                };
        ApiService.debugVerifyOtpOverride = ({
          required String phone,
          String email = '',
          required String code,
        }) async =>
            {
              'success': code == '123456',
              'isNewPatient': true,
              'accessToken': 'pat-jwt-s1',
              'refreshToken': 'pat-ref-s1',
              'user': {
                'id': 'pat-new-s1',
                'name': 'Patient',
                'phone': '9988776601',
                'email': 'user_9988776601@dentaguru.internal',
                'role': 'Patient',
                'age': '',
                'gender': '',
                'pincode': '',
                'city': '',
                'isProfileComplete': false,
              },
            };

        String? capturedPatientId;
        String? capturedName;
        ApiService.debugUpdatePatientProfileOverride = ({
          required String patientId,
          String? pincode,
          String? age,
          String? gender,
          String? profilePhoto,
          String? name,
          String? city,
          bool completeProfile = true,
        }) async {
          capturedPatientId = patientId;
          capturedName = name;
          return {
            'success': true,
            'user': {
              'id': patientId,
              'name': name ?? 'Kiran Kumar',
              'pincode': pincode,
              'age': age,
              'gender': gender,
              'isProfileComplete': true,
              'profileCompleted': true,
            },
          };
        };

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              routerConfig: appRouter,
            ),
          ),
        );
        await _pumpFrames(tester);

        // 1. OTP Login succeeds without blocking
        await tester.enterText(find.byType(TextFormField).first, '9988776601');
        await tester.tap(find.text('Send code'));
        await _pumpFrames(tester);

        final otpFields = find.byType(TextFormField);
        expect(otpFields, findsNWidgets(6));
        const digits = ['1', '2', '3', '4', '5', '6'];
        for (int i = 0; i < 6; i++) {
          await tester.enterText(otpFields.at(i), digits[i]);
          await tester.pump();
        }
        await _pumpFrames(tester);

        final verifyBtn =
            find.widgetWithText(ElevatedButton, 'Verify & continue');
        if (verifyBtn.evaluate().isNotEmpty) {
          await tester.ensureVisible(verifyBtn);
          await tester.tap(verifyBtn);
          await _pumpFrames(tester, count: 6);
        }

        // Patient Dashboard opens; session flags identify incomplete new patient
        expect(find.byType(PatientDashboardScreen), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
        final session = SessionService().currentSession;
        expect(session?.metadata['isNewPatient'], isTrue);
        expect(session?.metadata['requiresProfileCompletion'], isTrue);
        expect(session?.metadata['profileCompleted'], isFalse);

        // 2. Tap Online Consultation card (previously unguarded bypass!) -> opens Registration Form
        final onlineCard =
            find.byKey(const Key('patient_select_online_consultation_card'));
        await tester.ensureVisible(onlineCard);
        await tester.tap(onlineCard);
        await _pumpFrames(tester);

        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);
        expect(find.byType(FindDoctorsScreen), findsNothing);
        // Verified OTP mobile is pre-populated and read-only
        expect(find.text('+91 9988776601'), findsOneWidget);

        // 3. Complete Registration Form
        await tester.enterText(
          find.byKey(const Key('profile_completion_name_field')),
          'Kiran Kumar',
        );
        await tester.enterText(
          find.byKey(const Key('profile_completion_pincode_field')),
          '500081',
        );
        await tester.enterText(
          find.byKey(const Key('profile_completion_age_field')),
          '29',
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

        // In-place update against exact same patient UUID; session updated
        expect(capturedPatientId, equals('pat-new-s1'));
        expect(capturedName, equals('Kiran Kumar'));
        final updatedSession = SessionService().currentSession;
        expect(updatedSession?.metadata['profileCompleted'], isTrue);
        expect(updatedSession?.metadata['isNewPatient'], isFalse);
        expect(updatedSession?.metadata['requiresProfileCompletion'], isFalse);

        // Automatically continues to FindDoctorsScreen
        expect(find.byType(FindDoctorsScreen), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
      },
    );

    testWidgets(
      'Scenario 2: New patient dismissing Registration Form cannot bypass via Favourite Doctors, Favourite Clinics, Online/In-Person cards, Book Consultation, Refer a Friend, or Notifications',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await _seedNewStubPatientSession(
          userId: 'pat-new-s2',
          phone: '9988776602',
        );

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(
                key: ValueKey('post_restart_dashboard'),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);

        Future<void> expectGatedAndDismiss(Finder trigger, String label) async {
          await tester.ensureVisible(trigger);
          await tester.tap(trigger);
          await _pumpFrames(tester);
          expect(
            find.byType(PatientProfileCompletionScreen),
            findsOneWidget,
            reason: '$label must open Registration Form for new patient',
          );
          expect(find.byType(FindDoctorsScreen), findsNothing);
          expect(find.byType(MyFavouriteDoctorsScreen), findsNothing);
          expect(find.byType(MyFavouriteClinicsScreen), findsNothing);
          expect(find.byType(ReferAFriendScreen), findsNothing);
          expect(find.byType(BookVisitFlowDialog), findsNothing);

          await tester
              .tap(find.byKey(const Key('profile_completion_back_button')));
          await _pumpFrames(tester);
          expect(find.byType(PatientProfileCompletionScreen), findsNothing);
        }

        // Check every protected entry point including all previously unguarded ones
        await expectGatedAndDismiss(
          find.byKey(const Key('patient_select_online_consultation_card')),
          'Online Consultation card',
        );
        await expectGatedAndDismiss(
          find.byKey(const Key('patient_select_offline_consultation_card')),
          'In-Person Consultation card',
        );
        await expectGatedAndDismiss(
          find.byKey(const Key('home_my_favourite_doctors_option')),
          'My Favourite Doctors',
        );
        await expectGatedAndDismiss(
          find.byKey(const Key('home_my_favourite_clinics_option')),
          'My Favourite Clinics',
        );
        await expectGatedAndDismiss(
          find.text('Refer a Friend').first,
          'Refer a Friend',
        );
        await expectGatedAndDismiss(
          find.text('Book Consultation'),
          'Book Consultation FAB',
        );
        await expectGatedAndDismiss(
          find.byKey(const Key('patient_notifications_bell_button')),
          'Notifications bell',
        );

        // Verify favourites alone can NEVER bypass an explicit new/pending patient
        expect(
          PatientRegistrationGuard.isRegisteredPatient(
            patient: PatientProblemService().currentPatient,
            session: SessionService().currentSession,
            hasOperationalHistory: false,
            hasFavouriteHistory: true,
          ),
          isFalse,
        );
      },
    );

    testWidgets(
      'Scenario 3: After completing registration once, all protected features open normally without prompting again',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await _seedNewStubPatientSession(
          userId: 'pat-new-s3',
          phone: '9988776603',
        );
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
                'name': name ?? 'Priya Sharma',
                'pincode': pincode,
                'age': age,
                'gender': gender,
                'isProfileComplete': true,
                'profileCompleted': true,
              },
            };

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(
                key: ValueKey('post_restart_dashboard'),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);

        // Trigger registration via Book Consultation FAB
        await tester.tap(find.text('Book Consultation'));
        await _pumpFrames(tester);
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('profile_completion_name_field')),
          'Priya Sharma',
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

        // Opens BookVisitFlowDialog immediately
        expect(find.byType(BookVisitFlowDialog), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);

        // Close BookVisitFlowDialog
        final closeIcon = find.byIcon(Icons.close_rounded);
        if (closeIcon.evaluate().isNotEmpty) {
          await tester.tap(closeIcon.first);
          await _pumpFrames(tester);
        }

        // Now Favourite Doctors opens directly without registration prompt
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

        // And Favourite Clinics opens directly without registration prompt
        final favClinics =
            find.byKey(const Key('home_my_favourite_clinics_option'));
        await tester.ensureVisible(favClinics);
        await tester.tap(favClinics);
        await _pumpFrames(tester);
        expect(find.byType(MyFavouriteClinicsScreen), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
      },
    );

    testWidgets(
      'Scenario 4: Existing registered patients (real legacy profile without gender OR historical operational records) never see Registration Form',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // 4A. Legacy patient with real name & city, but missing gender (isProfileComplete == false)
        const existingId = 'pat-legacy-s4';
        await SessionService().saveSession(
          token: 'jwt-legacy-s4',
          role: 'Patient',
          userId: existingId,
          phone: '9848011122',
          name: 'Lakshmi Devi',
          email: 'lakshmi@example.com',
          metadata: const {
            'isNewPatient': false,
            'city': 'Hyderabad',
          },
        );
        PatientProblemService().currentPatient = PatientProfile(
          id: existingId,
          name: 'Lakshmi Devi',
          phone: '9848011122',
          email: 'lakshmi@example.com',
          city: 'Hyderabad',
          gender: '', // missing mandatory field from legacy schema
        );
        expect(PatientProblemService().currentPatient.isProfileComplete, isFalse);

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(
                key: ValueKey('post_restart_dashboard'),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);

        // Tapping Online Consultation opens FindDoctorsScreen directly (no registration form!)
        final onlineCard =
            find.byKey(const Key('patient_select_online_consultation_card'));
        await tester.ensureVisible(onlineCard);
        await tester.tap(onlineCard);
        await _pumpFrames(tester);
        expect(find.byType(FindDoctorsScreen), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);

        Navigator.of(tester.element(find.byType(FindDoctorsScreen))).pop();
        await _pumpFrames(tester);

        // Tapping Book Consultation FAB opens BookVisitFlowDialog directly
        await tester.tap(find.text('Book Consultation'));
        await _pumpFrames(tester);
        expect(find.byType(BookVisitFlowDialog), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);

        // 4B. Unit check: legacy patient with stub name 'Patient' + historical appointment is STILL protected
        final legacyStubSession = UserSession(
          token: 'jwt-legacy-hist',
          role: 'Patient',
          userId: 'pat-legacy-hist-4b',
          name: 'Patient',
          createdAt: DateTime.now(),
          expiresAt: DateTime.now().add(const Duration(hours: 2)),
          metadata: const {'requiresProfileCompletion': true},
        );
        expect(
          PatientRegistrationGuard.isRegisteredPatient(
            patient: PatientProfile(
              id: 'pat-legacy-hist-4b',
              name: 'Patient',
              phone: '9848011133',
            ),
            session: legacyStubSession,
            hasOperationalHistory: true,
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'Scenario 5: Registration API failure does NOT mark patient registered, displays error, keeps features blocked, and allows retry',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await _seedNewStubPatientSession(
          userId: 'pat-new-s5',
          phone: '9988776605',
        );

        bool shouldFail = true;
        ApiService.debugUpdatePatientProfileOverride = ({
          required String patientId,
          String? pincode,
          String? age,
          String? gender,
          String? profilePhoto,
          String? name,
          String? city,
          bool completeProfile = true,
        }) async {
          if (shouldFail) {
            return {
              'success': false,
              'message': 'Temporary server timeout. Please retry.',
            };
          }
          return {
            'success': true,
            'user': {
              'id': patientId,
              'name': name ?? 'Retry Patient',
              'gender': gender,
              'isProfileComplete': true,
              'profileCompleted': true,
            },
          };
        };

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(
                key: ValueKey('post_restart_dashboard'),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);

        // Open registration via Favourite Doctors
        final favDocs =
            find.byKey(const Key('home_my_favourite_doctors_option'));
        await tester.ensureVisible(favDocs);
        await tester.tap(favDocs);
        await _pumpFrames(tester);
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);

        // Fill & submit while backend fails
        await tester.enterText(
          find.byKey(const Key('profile_completion_name_field')),
          'Retry Patient',
        );
        final maleChip = find.byKey(const Key('profile_completion_gender_Male'));
        await tester.ensureVisible(maleChip);
        await tester.tap(maleChip);
        await _pumpFrames(tester);

        final submitBtn =
            find.byKey(const Key('profile_completion_submit_button'));
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await _pumpFrames(tester, count: 5);

        // Error displayed, NOT marked registered, still on registration screen
        expect(
          find.text('Temporary server timeout. Please retry.'),
          findsWidgets,
        );
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);
        expect(find.byType(MyFavouriteDoctorsScreen), findsNothing);
        expect(
          SessionService().currentSession?.metadata['profileCompleted'],
          isNot(true),
        );
        expect(
          PatientRegistrationGuard.isRegisteredPatient(
            patient: PatientProblemService().currentPatient,
            session: SessionService().currentSession,
            hasOperationalHistory: false,
          ),
          isFalse,
        );

        // Dismiss and try another feature -> still blocked!
        ScaffoldMessenger.of(
          tester.element(find.byType(PatientProfileCompletionScreen)),
        ).clearSnackBars();
        await _pumpFrames(tester);
        await tester
            .tap(find.byKey(const Key('profile_completion_back_button')));
        await _pumpFrames(tester);
        await tester.tap(find.text('Book Consultation'));
        await _pumpFrames(tester);
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);
        expect(find.byType(BookVisitFlowDialog), findsNothing);

        // Now API recovers -> retry succeeds and opens BookVisitFlowDialog
        shouldFail = false;
        await tester.enterText(
          find.byKey(const Key('profile_completion_name_field')),
          'Retry Patient',
        );
        final retryMaleChip =
            find.byKey(const Key('profile_completion_gender_Male'));
        await tester.ensureVisible(retryMaleChip);
        await tester.tap(retryMaleChip);
        await _pumpFrames(tester);
        final retrySubmitBtn =
            find.byKey(const Key('profile_completion_submit_button'));
        await tester.ensureVisible(retrySubmitBtn);
        await tester.tap(retrySubmitBtn);
        await _pumpFrames(tester, count: 6);

        expect(
          SessionService().currentSession?.metadata['profileCompleted'],
          isTrue,
        );
        expect(find.byType(BookVisitFlowDialog), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
      },
    );

    testWidgets(
      'Scenario 6: App restart preserves incomplete state (stays gated, including deep-linked tab) and preserves completed state (stays registered)',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await _seedNewStubPatientSession(
          userId: 'pat-new-s6',
          phone: '9988776606',
        );

        // 6A. Simulate cold app restart BEFORE completing registration
        SessionService().resetInMemoryCacheForTest();
        await PatientProblemService().clearPatientSessionCache();
        final restoredIncomplete =
            await tester.runAsync(() => SessionService().restoreAppSession());

        expect(restoredIncomplete, isNotNull);
        expect(restoredIncomplete?.metadata['isNewPatient'], isTrue);
        expect(
          restoredIncomplete?.metadata['requiresProfileCompletion'],
          isTrue,
        );
        expect(
          PatientRegistrationGuard.isRegisteredPatient(
            patient: PatientProblemService().currentPatient,
            session: restoredIncomplete,
            hasOperationalHistory: false,
          ),
          isFalse,
        );

        // Deep-linked /patient?tab=1 (initialTabIndex: 1) before registration triggers Registration Form
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(initialTabIndex: 1),
            ),
          ),
        );
        await _pumpFrames(tester, count: 5);
        expect(find.byType(PatientProfileCompletionScreen), findsOneWidget);
        expect(find.byType(FindDoctorsScreen), findsNothing);

        // 6B. Complete registration now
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
                'name': name ?? 'Suresh Reddy',
                'pincode': pincode,
                'age': age,
                'gender': gender,
                'isProfileComplete': true,
                'profileCompleted': true,
              },
            };

        await tester.enterText(
          find.byKey(const Key('profile_completion_name_field')),
          'Suresh Reddy',
        );
        await tester.enterText(
          find.byKey(const Key('profile_completion_pincode_field')),
          '500032',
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
        expect(find.byType(FindDoctorsScreen), findsOneWidget);

        // Simulate cold app restart AFTER completing registration
        SessionService().resetInMemoryCacheForTest();
        await PatientProblemService().clearPatientSessionCache();
        final restoredCompleted =
            await tester.runAsync(() => SessionService().restoreAppSession());

        expect(restoredCompleted, isNotNull);
        expect(restoredCompleted?.metadata['profileCompleted'], isTrue);
        expect(restoredCompleted?.metadata['isNewPatient'], isFalse);
        expect(
          restoredCompleted?.metadata['requiresProfileCompletion'],
          isFalse,
        );
        expect(
          PatientRegistrationGuard.isRegisteredPatient(
            patient: PatientProblemService().currentPatient,
            session: restoredCompleted,
            hasOperationalHistory: false,
          ),
          isTrue,
        );

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(
                key: ValueKey('post_restart_dashboard'),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);

        // Tapping Favourite Clinics opens directly without registration prompt
        final favClinics =
            find.byKey(const Key('home_my_favourite_clinics_option'));
        await tester.ensureVisible(favClinics);
        await tester.tap(favClinics);
        await _pumpFrames(tester);
        expect(find.byType(MyFavouriteClinicsScreen), findsOneWidget);
        expect(find.byType(PatientProfileCompletionScreen), findsNothing);
      },
    );
  });
}
