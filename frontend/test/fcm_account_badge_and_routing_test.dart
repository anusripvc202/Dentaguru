import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/app_badge_service.dart';
import 'package:dentaguru/core/services/firebase_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_dashboard.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final appliedBadgeCounts = <int>[];
  int cancelAllCount = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (MethodCall call) async => null,
    );
    appliedBadgeCounts.clear();
    cancelAllCount = 0;

    final badge = AppBadgeService();
    badge.resetForTesting();
    badge.debugNativeUpdateOverride = (count) async => appliedBadgeCounts.add(count);
    badge.debugCancelAllNotificationsOverride = () async => cancelAllCount++;

    FirebaseService.debugNavigateOverride = null;
    FirebaseService.clearPendingNotificationForTesting();
    ApiService.debugLogoutCurrentDeviceOverride = null;
    SessionService().resetInMemoryCacheForTest();
    await PatientProblemService().clearAllDataAndStorage();
  });

  tearDown(() async {
    AppBadgeService().resetForTesting();
    FirebaseService.debugNavigateOverride = null;
    FirebaseService.clearPendingNotificationForTesting();
    ApiService.debugLogoutCurrentDeviceOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    await PatientProblemService().clearAllDataAndStorage();
  });

  group('Account-Based FCM Routing, Click Handling & App Badge Lifecycle', () {
    test('Resolves notification routes accurately across Patient, Doctor, Clinic, Coordinator, and Admin with stale-ID protection', () {
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'referral', 'referralId': 'ref-1'},
          userRole: 'Patient',
        ),
        '/patient?tab=0',
      );
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'referral', 'referralId': 'ref-1'},
          userRole: 'Dentist',
        ),
        '/dentist?tab=2',
      );
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'clinic_new_referral', 'referralId': 'ref-1'},
          userRole: 'Clinic',
        ),
        '/clinic?tab=1',
      );
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'coordinator_escalation', 'requestId': 'req-1'},
          userRole: 'Sub-Admin',
        ),
        '/sub-admin',
      );
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'problem_request', 'requestId': 'req-2'},
          userRole: 'ADMIN',
        ),
        '/admin',
      );
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'referral', 'referralId': 'ref-2'},
          userRole: 'MAIN_ADMIN',
        ),
        '/admin/referrals',
      );
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'type': 'record_shared', 'recordId': 'rec-1'},
          userRole: 'Dentist',
        ),
        '/dentist?tab=1',
      );

      // Stale or 'null' doctorId must NEVER generate openBookingDoctorId=null
      expect(
        FirebaseService.resolveRouteFromNotificationData(
          {'notificationType': 'EARLY_SLOT_RELEASED', 'doctorId': 'null'},
          userRole: 'Patient',
        ),
        '/patient?tab=0',
      );
    });

    test('Ignores notification tap addressed to previous user account after account switch', () async {
      final navigated = <String>[];
      FirebaseService.debugNavigateOverride = navigated.add;

      await SessionService().saveSession(
        token: 'tok-user-b',
        role: 'Dentist',
        userId: 'doc-user-b',
        name: 'Dr. B',
      );

      // Push addressed explicitly to previous User A must be ignored
      FirebaseService.handleNotificationPayload(
        {
          'type': 'appointment_confirmed',
          'recipientId': 'pat-user-a',
          'recipientRole': 'Patient',
        },
        source: 'background_tap',
      );
      expect(navigated, isEmpty);

      // Push addressed to current User B routes accurately
      FirebaseService.handleNotificationPayload(
        {
          'type': 'NEW_REFERRAL',
          'recipientId': 'doc-user-b',
          'recipientRole': 'Dentist',
        },
        source: 'background_tap',
      );
      expect(navigated, ['/dentist?tab=2']);
    });

    test('Account switch rejects foreign push badges, clears badge on logout, and calls backend logout endpoint', () async {
      final badge = AppBadgeService();
      int backendLogoutCalls = 0;
      ApiService.debugLogoutCurrentDeviceOverride = ({String? sessionId}) async {
        backendLogoutCalls++;
        return {'success': true, 'revoked': true};
      };

      await SessionService().saveSession(
        token: 'tok-pat-a',
        role: 'Patient',
        userId: 'pat-a',
        sessionId: 'sid-a',
        name: 'Patient A',
      );
      await badge.setActiveUser(userId: 'pat-a', role: 'Patient');

      // Foreground push for Patient A increments/sets badge
      final applied = await badge.handleForegroundPushBadge({
        'recipientId': 'pat-a',
        'recipientRole': 'Patient',
        'unreadCount': '3',
      });
      expect(applied, 3);
      expect(badge.currentCount, 3);

      // Push for Patient B must NOT leak onto Patient A's icon badge (count stays 3, never 9)
      final leaked = await badge.handleForegroundPushBadge({
        'recipientId': 'pat-b',
        'recipientRole': 'Patient',
        'unreadCount': '9',
      });
      expect(leaked, 3);
      expect(badge.currentCount, 3);

      // Logout clears active session, backend device binding, and clears launcher badge to 0
      await SessionService().clearSession(notifyBackend: true);
      expect(backendLogoutCalls, 1);
      expect(badge.currentCount, 0);
      expect(cancelAllCount, greaterThanOrEqualTo(1));
    });

    testWidgets('Dentist and Clinic dashboards replay pending terminated-app notification tap navigation on mount', timeout: const Timeout(Duration(seconds: 20)), (tester) async {
      final navigated = <String>[];
      // First defer tap before session/override is active
      FirebaseService.handleNotificationPayload(
        {
          'type': 'NEW_REFERRAL',
          'recipientId': 'doc-mount-1',
          'recipientRole': 'Dentist',
        },
        source: 'terminated_launch',
      );

      await tester.runAsync(() async {
        await SessionService().saveSession(
          token: 'tok-doc-mount',
          role: 'Dentist',
          userId: 'doc-mount-1',
          name: 'Dr. Mount',
        );
      });
      PatientProblemService().registerDoctor(
        id: 'doc-mount-1',
        userId: 'doc-mount-1',
        name: 'Dr. Mount',
        email: 'drmount@example.com',
        phone: '9876543210',
        licenseNumber: 'MED-12345',
        experienceYears: 5,
        specialty: 'General Dentistry',
        clinicName: 'Mount Clinic',
        skipApiRegister: true,
      );

      FirebaseService.debugNavigateOverride = navigated.add;
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DentistTimelineScreen()),
        ),
      );
      await tester.pump();
      expect(navigated, ['/dentist?tab=2']);

      // Cleanly dispose DentistTimelineScreen before mounting ClinicDashboardScreen
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // Now test Clinic terminated-app replay
      navigated.clear();
      FirebaseService.debugNavigateOverride = null;
      await tester.runAsync(() async {
        await SessionService().clearSession(notifyBackend: false);
      });

      FirebaseService.handleNotificationPayload(
        {
          'type': 'clinic_new_referral',
          'recipientId': 'clinic-mount-1',
          'recipientRole': 'Clinic',
        },
        source: 'terminated_launch',
      );

      await tester.runAsync(() async {
        await SessionService().saveSession(
          token: 'tok-clinic-mount',
          role: 'Clinic',
          userId: 'clinic-mount-1',
          name: 'Mount Clinic',
        );
      });
      PatientProblemService().setAuthenticatedClinicSession(
        id: 'clinic-mount-1',
        clinicName: 'Mount Clinic',
      );
      FirebaseService.debugNavigateOverride = navigated.add;

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ClinicDashboardScreen()),
        ),
      );
      await tester.pump();
      expect(navigated, ['/clinic?tab=1']);

      // Cleanly dispose ClinicDashboardScreen timers/subscriptions
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
    });
  });
}
