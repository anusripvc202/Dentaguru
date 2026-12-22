import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/app_badge_service.dart';
import 'package:dentaguru/core/services/firebase_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:dentaguru/features/patient/presentation/widgets/referred_patients_sheet.dart';

void _installMocks() {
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
      ({bool includeUnavailable = false}) async => ['English'];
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

void _clearMocks() {
  FirebaseService.debugNavigateOverride = null;
  FirebaseService.clearPendingNotificationForTesting();
  FirebaseService.notificationTapEvents.value = null;
  AppBadgeService().resetForTesting();
  ApiService.debugFetchCurrentPatientProfileOverride = null;
  ApiService.debugFetchAppointmentsOverride = null;
  ApiService.debugAdminAppointmentsOverride = null;
  ApiService.debugFetchNotificationsOverride = null;
  ApiService.debugFetchDoctorLanguagesOverride = null;
  ApiService.debugFetchDentistsOverride = null;
  ApiService.debugFetchClinicsOverride = null;
  ApiService.debugFetchDoctorReferralsOverride = null;
  ApiService.debugFetchClinicReferralsOverride = null;
  ApiService.debugFetchConversationsOverride = null;
}

Future<void> _pumpFrames(WidgetTester tester, {int count = 4}) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AppBadgeService().resetForTesting();
    _installMocks();
    FirebaseService.debugNavigateOverride = null;
    FirebaseService.clearPendingNotificationForTesting();
    FirebaseService.notificationTapEvents.value = null;
    await SessionService().clearSession(notifyBackend: false);
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    _clearMocks();
    await SessionService().clearSession(notifyBackend: false);
    await PatientProblemService().clearAllData();
  });

  group('GS HEALTH – Push Notification Tap Routing & App Icon Badge', () {
    test('Resolves exact role-based routes for all 5 roles & Doctor Sent Referrals', () {
      // Doctor Sent Referral status updates -> Sent Referrals sheet
      for (final sentType in [
        'REFERRAL_ACCEPTED',
        'REFERRAL_REJECTED',
        'REFERRAL_CONTACTED',
        'REFERRAL_COMPLETED',
      ]) {
        final route = FirebaseService.resolveRouteFromNotificationData(
          {'type': sentType, 'referralId': 'ref-99', 'notificationId': 'n-1'},
          userRole: 'Dentist',
        );
        expect(route, contains('/dentist'));
        expect(route, contains('openSection=sent_referrals'));
        expect(route, contains('referralId=ref-99'));
      }

      // Doctor incoming referral -> Requests tab (tab 2)
      final docIncoming = FirebaseService.resolveRouteFromNotificationData(
        {'type': 'new_referral', 'referralId': 'ref-100'},
        userRole: 'Dentist',
      );
      expect(docIncoming, contains('/dentist'));
      expect(docIncoming, contains('tab=2'));
      expect(docIncoming, contains('openSection=received_referrals'));

      // Patient referral -> opens Patient Referrals sheet
      final patRef = FirebaseService.resolveRouteFromNotificationData(
        {'type': 'patient_referral', 'referralId': 'ref-200'},
        userRole: 'Patient',
      );
      expect(patRef, contains('/patient'));
      expect(patRef, contains('openSection=referrals'));

      // Patient appointment -> Visits tab (tab 2)
      final patAppt = FirebaseService.resolveRouteFromNotificationData(
        {'type': 'appointment_booked', 'appointmentId': 'apt-1'},
        userRole: 'Patient',
      );
      expect(patAppt, contains('/patient'));
      expect(patAppt, contains('tab=2'));
      expect(patAppt, contains('appointmentId=apt-1'));

      // Patient prescription -> Health Locker (tab 3)
      final patRx = FirebaseService.resolveRouteFromNotificationData(
        {'type': 'prescription_issued'},
        userRole: 'Patient',
      );
      expect(patRx, contains('/patient'));
      expect(patRx, contains('tab=3'));

      // Clinic referral -> Referrals tab (tab 1)
      final clinicRef = FirebaseService.resolveRouteFromNotificationData(
        {'type': 'clinic_referral', 'referralId': 'ref-300'},
        userRole: 'Clinic',
      );
      expect(clinicRef, contains('/clinic'));
      expect(clinicRef, contains('tab=1'));

      // Main Admin appointment / referral / verification
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'admin_appointment_booked'},
          userRole: 'ADMIN',
        ),
        contains('/admin?tab=4'),
      );
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'referral_created'},
          userRole: 'ADMIN',
        ),
        equals('/admin/referrals'),
      );
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'clinic_verification_submitted'},
          userRole: 'ADMIN',
        ),
        contains('/admin?tab=1'),
      );

      // Sub-Admin / Coordinator notification -> Sub-Admin notifications view
      final subAdminRoute = FirebaseService.resolveRouteFromNotificationData(
        {'type': 'coordinator_assignment'},
        userRole: 'Sub-Admin',
      );
      expect(subAdminRoute, contains('/sub-admin'));
      expect(subAdminRoute, contains('openSection=notifications'));

      // Native silent badge-sync tap -> open notifications for active role
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'open_notifications', 'openNotifications': 'true'},
          userRole: 'Clinic',
        ),
        contains('/clinic?tab=0&openSection=notifications'),
      );
    });

    test('Terminated launch defers tap until session restores and accepts Doctor dentistId metadata alias', () async {
      // Terminated state: no session yet -> queues _pendingNotificationData
      FirebaseService.handleNotificationPayload(
        {
          'type': 'REFERRAL_ACCEPTED',
          'recipientId': 'dentist-entity-42',
          'referralId': 'ref-42',
          'notificationId': 'notif-42',
        },
        source: 'terminated_launch',
      );
      expect(FirebaseService.pendingNotificationDataForTesting, isNotNull);

      // Restore Doctor session where session.userId = users.id and metadata.dentistId = dentists.id
      await SessionService().saveSession(
        token: 'doc-jwt-42',
        role: 'Dentist',
        userId: 'user-doc-42',
        name: 'Dr. Loke',
        metadata: const {
          'dentistId': 'dentist-entity-42',
          'userId': 'user-doc-42',
        },
      );

      String? navigatedRoute;
      FirebaseService.debugNavigateOverride = (r) => navigatedRoute = r;

      final consumed = FirebaseService.consumePendingNotificationNavigation();
      expect(consumed, isTrue);
      expect(navigatedRoute, isNotNull);
      expect(navigatedRoute, contains('/dentist'));
      expect(navigatedRoute, contains('openSection=sent_referrals'));
      expect(navigatedRoute, contains('referralId=ref-42'));
      expect(FirebaseService.pendingNotificationDataForTesting, isNull);
    });

    testWidgets(
      'Foreground/Background same-route tap on already-mounted PatientDashboard switches tab & opens Referrals sheet',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await SessionService().saveSession(
          token: 'pat-jwt-1',
          role: 'Patient',
          userId: 'pat-u1',
          name: 'Anu Sri',
          phone: '9848011122',
          metadata: const {'profileCompleted': true, 'gender': 'Female'},
        );
        PatientProblemService().currentPatient = PatientProfile(
          id: 'pat-u1',
          name: 'Anu Sri',
          phone: '9848011122',
          gender: 'Female',
        );
        PatientProblemService().beginPatientRegistrationSession(
          userId: 'pat-u1',
          initialStatus: PatientRegistrationStatus.registered,
        );

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: PatientDashboardScreen(key: ValueKey('pat_tap_dash')),
            ),
          ),
        );
        await _pumpFrames(tester);

        // Tap a referral notification while already mounted on PatientDashboard tab 0
        FirebaseService.handleNotificationPayload(
          {
            'type': 'patient_referral',
            'recipientId': 'pat-u1',
            'referralId': 'ref-77',
          },
          source: 'foreground_tap',
        );
        await _pumpFrames(tester);

        expect(find.byType(ReferredPatientsSheet), findsOneWidget);
      },
    );

    testWidgets(
      'Foreground/Background same-route tap on already-mounted DentistTimeline opens Sent Referrals on REFERRAL_ACCEPTED',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await SessionService().saveSession(
          token: 'doc-jwt-99',
          role: 'Dentist',
          userId: 'doc-user-99',
          name: 'Dr. Raghu',
          metadata: const {
            'dentistId': 'dentist-99',
            'userId': 'doc-user-99',
          },
        );

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: DentistTimelineScreen(key: ValueKey('doc_tap_dash')),
            ),
          ),
        );
        await _pumpFrames(tester);

        // Doctor A taps REFERRAL_ACCEPTED notification addressed to dentist-99 -> Sent Referrals opens!
        FirebaseService.handleNotificationPayload(
          {
            'type': 'REFERRAL_ACCEPTED',
            'recipientId': 'dentist-99',
            'referralId': 'ref-sent-99',
          },
          source: 'background_tap',
        );
        await _pumpFrames(tester);

        expect(find.byType(ReferredPatientsSheet), findsOneWidget);
      },
    );

    test('AppBadgeService isolates accounts, avoids duplicate increments, and clears on read/logout', () async {
      final nativeCounts = <int>[];
      int cancelAllCalls = 0;
      AppBadgeService().debugNativeUpdateOverride = (c) async => nativeCounts.add(c);
      AppBadgeService().debugCancelAllNotificationsOverride = () async => cancelAllCalls++;

      await AppBadgeService().setActiveUser(
        userId: 'pat-1',
        role: 'Patient',
      );

      // Push with explicit server unreadCount = 3 -> badge sets to 3
      final c1 = await AppBadgeService().handleForegroundPushBadge({
        'notificationId': 'n-101',
        'recipientId': 'pat-1',
        'recipientRole': 'Patient',
        'unreadCount': '3',
      });
      expect(c1, equals(3));

      // Duplicate delivery of same notificationId without unreadCount does NOT double-increment!
      final c2 = await AppBadgeService().handleForegroundPushBadge({
        'notificationId': 'n-101',
        'recipientId': 'pat-1',
        'recipientRole': 'Patient',
      });
      expect(c2, equals(3));

      // Push for another patient account is ignored (strict per-user isolation)
      final cForeign = await AppBadgeService().handleForegroundPushBadge({
        'notificationId': 'n-999',
        'recipientId': 'pat-other-2',
        'recipientRole': 'Patient',
        'unreadCount': '10',
      });
      expect(cForeign, equals(3));

      // Push for Doctor role while Patient is logged in is ignored
      final cDoctor = await AppBadgeService().handleForegroundPushBadge({
        'notificationId': 'n-888',
        'recipientId': 'doc-1',
        'recipientRole': 'Dentist',
        'unreadCount': '7',
      });
      expect(cDoctor, equals(3));

      // Marking all read clears badge to 0 and cancels OS notifications
      await AppBadgeService().updateBadgeCount(0, userId: 'pat-1', role: 'Patient');
      expect(AppBadgeService().currentCount, equals(0));
      expect(nativeCounts.last, equals(0));
      expect(cancelAllCalls, greaterThanOrEqualTo(1));
    });
  });
}
