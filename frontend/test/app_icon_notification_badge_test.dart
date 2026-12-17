import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/app_badge_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final appliedCounts = <int>[];
  int cancelAllCalls = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    appliedCounts.clear();
    cancelAllCalls = 0;

    final badge = AppBadgeService();
    badge.resetForTesting();
    badge.debugNativeUpdateOverride = (count) async {
      appliedCounts.add(count);
    };
    badge.debugCancelAllNotificationsOverride = () async {
      cancelAllCalls++;
    };

    SessionService().resetInMemoryCacheForTest();
    final svc = PatientProblemService();
    svc.clearDoctorSessionCache();
    await svc.clearPatientSessionCache();
    appliedCounts.clear();
    cancelAllCalls = 0;
  });

  tearDown(() {
    AppBadgeService().resetForTesting();
  });

  group('App Icon Notification Badge Lifecycle', () {
    test('1 & 2. Single and multiple notifications update badge accurately and format counts', () async {
      final badge = AppBadgeService();
      await badge.setActiveUser(userId: 'pat-1', role: 'Patient');

      // 1 unread notification -> badge shows 1
      await badge.handleForegroundPushBadge({
        'recipientId': 'pat-1',
        'recipientRole': 'Patient',
        'unreadCount': '1',
      });
      expect(badge.currentCount, 1);
      expect(appliedCounts.last, 1);
      expect(AppBadgeService.formatBadgeCount(1), '1');

      // 5 unread notifications -> badge shows 5
      await badge.handleForegroundPushBadge({
        'recipientId': 'pat-1',
        'recipientRole': 'Patient',
        'unreadCount': '5',
      });
      expect(badge.currentCount, 5);
      expect(appliedCounts.last, 5);
      expect(AppBadgeService.formatBadgeCount(5), '5');

      // 10+ and 100+ counts
      await badge.handleForegroundPushBadge({
        'recipientId': 'pat-1',
        'recipientRole': 'Patient',
        'unreadCount': '12',
      });
      expect(badge.currentCount, 12);
      expect(AppBadgeService.formatBadgeCount(12), '12');
      expect(AppBadgeService.formatBadgeCount(120), '99+');
      expect(AppBadgeService.formatBadgeCount(0), '');
    });

    test('3, 4 & 5. Syncing, marking one read, and marking all read keeps badge synchronized and clears at 0', () async {
      final svc = PatientProblemService();
      final badge = AppBadgeService();

      await SessionService().saveSession(
        token: 'tok-pat-1',
        role: 'Patient',
        userId: 'pat-101',
        name: 'Anu',
      );
      svc.currentPatient = PatientProfile(id: 'pat-101', name: 'Anu');
      await badge.setActiveUser(userId: 'pat-101', role: 'Patient');

      svc.seedNotificationsForTesting([
        AppNotificationModel(
          id: 'n-1',
          recipientRole: 'Patient',
          recipientId: 'pat-101',
          title: 'Appointment Confirmed',
          message: 'Visit confirmed for 10:00 AM',
          timestamp: DateTime(2026, 12, 9, 10, 0),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'n-2',
          recipientRole: 'Patient',
          recipientId: 'pat-101',
          title: 'Prescription Ready',
          message: 'Your prescription is available',
          timestamp: DateTime(2026, 12, 9, 10, 5),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'n-3',
          recipientRole: 'Patient',
          recipientId: 'pat-101',
          title: 'Follow-up Reminder',
          message: 'Upcoming dental checkup',
          timestamp: DateTime(2026, 12, 9, 10, 10),
          isRead: false,
        ),
      ]);

      await svc.syncAppIconBadge(role: 'Patient', userId: 'pat-101', force: true);
      expect(badge.currentCount, 3);
      expect(appliedCounts.last, 3);

      // Mark 1 notification as read -> decreases to 2
      await svc.markNotificationRead('n-1');
      expect(badge.currentCount, 2);
      expect(appliedCounts.last, 2);

      // Mark all notifications as read -> badge disappears (0) and cancels active tray alerts
      final cancelsBefore = cancelAllCalls;
      await svc.markAllNotificationsRead('Patient');
      expect(badge.currentCount, 0);
      expect(appliedCounts.last, 0);
      expect(cancelAllCalls, greaterThan(cancelsBefore));
    });

    test('6 & 7. Background and terminated-state push notifications update persisted badge for active user only', () async {
      final badge = AppBadgeService();
      await badge.setActiveUser(userId: 'doc-22', role: 'Dentist');
      await badge.updateBadgeCount(1, userId: 'doc-22', role: 'Dentist', force: true);

      // Simulate terminated isolate (in-memory state reset while SharedPreferences retains active user + count)
      badge.resetForTesting();
      badge.debugNativeUpdateOverride = (count) async {
        appliedCounts.add(count);
      };

      // Push without explicit unreadCount increments persisted count 1 -> 2
      final countAfterBg1 = await badge.handleBackgroundPushBadge({
        'recipientId': 'doc-22',
        'recipientRole': 'Dentist',
        'type': 'referral',
      });
      expect(countAfterBg1, 2);
      expect(appliedCounts.last, 2);

      // Push with explicit server unreadCount updates to exact count (6)
      final countAfterBg2 = await badge.handleBackgroundPushBadge({
        'recipientId': 'doc-22',
        'recipientRole': 'Dentist',
        'unreadCount': '6',
      });
      expect(countAfterBg2, 6);
      expect(appliedCounts.last, 6);

      // Push intended for a DIFFERENT doctor must NOT alter active user's badge
      final countAfterForeign = await badge.handleBackgroundPushBadge({
        'recipientId': 'doc-999',
        'recipientRole': 'Dentist',
        'unreadCount': '15',
      });
      expect(countAfterForeign, 6);
      expect(appliedCounts.last, 6);
    });

    test('8. Logout clears badge and blocks unauthenticated pushes; switching accounts resets previous badge', () async {
      final badge = AppBadgeService();
      await badge.setActiveUser(userId: 'pat-A', role: 'Patient');
      await badge.updateBadgeCount(4, userId: 'pat-A', role: 'Patient', force: true);
      expect(badge.currentCount, 4);

      // Logout clears badge & active user
      await SessionService().clearSession();
      expect(badge.currentCount, 0);
      expect(badge.activeUserId, isEmpty);
      expect(appliedCounts.last, 0);

      // Unauthenticated background push must never display a badge
      final unauthCount = await badge.handleBackgroundPushBadge({
        'recipientId': 'pat-A',
        'recipientRole': 'Patient',
        'unreadCount': '9',
      });
      expect(unauthCount, 0);

      // Login as User B -> starts cleanly at 0 and only counts User B's notifications
      await badge.setActiveUser(userId: 'pat-B', role: 'Patient');
      await badge.updateBadgeCount(2, userId: 'pat-B', role: 'Patient', force: true);
      expect(badge.currentCount, 2);

      // Switch directly to Doctor C -> clears User B's badge immediately
      await badge.setActiveUser(userId: 'doc-C', role: 'Dentist');
      expect(badge.currentCount, 0);
      expect(appliedCounts.last, 0);
    });

    test('9. Role-based isolation across Patient, Doctor, Clinic, and Admin accounts', () async {
      final svc = PatientProblemService();
      final badge = AppBadgeService();

      final mixedNotifications = [
        AppNotificationModel(
          id: 'p-1',
          recipientRole: 'Patient',
          recipientId: 'pat-1',
          title: 'Patient Alert 1',
          message: 'Msg 1',
          timestamp: DateTime(2026, 12, 9, 9, 0),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'p-2',
          recipientRole: 'Patient',
          recipientId: 'pat-2',
          title: 'Other Patient Alert',
          message: 'Msg 2',
          timestamp: DateTime(2026, 12, 9, 9, 1),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'd-1',
          recipientRole: 'Dentist',
          recipientId: 'doc-1',
          title: 'Doctor Alert 1',
          message: 'Msg 3',
          timestamp: DateTime(2026, 12, 9, 9, 2),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'd-2',
          recipientRole: 'Dentist',
          recipientId: 'doc-1',
          title: 'Doctor Alert 2',
          message: 'Msg 4',
          timestamp: DateTime(2026, 12, 9, 9, 3),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'c-1',
          recipientRole: 'Clinic',
          recipientId: 'clinic-1',
          title: 'Clinic Alert 1',
          message: 'Msg 5',
          timestamp: DateTime(2026, 12, 9, 9, 4),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'c-2',
          recipientRole: 'Clinic',
          recipientId: 'clinic-1',
          title: 'Clinic Alert 2',
          message: 'Msg 6',
          timestamp: DateTime(2026, 12, 9, 9, 5),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'c-3',
          recipientRole: 'Clinic',
          recipientId: 'clinic-1',
          title: 'Clinic Alert 3',
          message: 'Msg 7',
          timestamp: DateTime(2026, 12, 9, 9, 6),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'a-1',
          recipientRole: 'Admin',
          recipientId: 'ALL_ADMINS',
          title: 'Admin Alert 1',
          message: 'Msg 8',
          timestamp: DateTime(2026, 12, 9, 9, 7),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'a-2',
          recipientRole: 'Admin',
          recipientId: 'ALL_ADMINS',
          title: 'Admin Alert 2',
          message: 'Msg 9',
          timestamp: DateTime(2026, 12, 9, 9, 8),
          isRead: true,
        ),
      ];

      // Patient pat-1 sees ONLY 1 unread (never pat-2, doc-1, clinic-1, or admin)
      await SessionService().saveSession(token: 't1', role: 'Patient', userId: 'pat-1');
      svc.currentPatient = PatientProfile(id: 'pat-1', name: 'Patient One');
      svc.seedNotificationsForTesting(mixedNotifications);
      await badge.setActiveUser(userId: 'pat-1', role: 'Patient');
      await svc.syncAppIconBadge(role: 'Patient', userId: 'pat-1', force: true);
      expect(badge.currentCount, 1);

      // Doctor doc-1 sees ONLY 2 unread
      await SessionService().saveSession(token: 't2', role: 'Dentist', userId: 'doc-1');
      svc.seedNotificationsForTesting(mixedNotifications);
      await badge.setActiveUser(userId: 'doc-1', role: 'Dentist');
      await svc.syncAppIconBadge(role: 'Dentist', userId: 'doc-1', force: true);
      expect(badge.currentCount, 2);

      // Clinic clinic-1 sees ONLY 3 unread
      await SessionService().saveSession(token: 't3', role: 'Clinic', userId: 'clinic-1');
      svc.seedNotificationsForTesting(mixedNotifications);
      await badge.setActiveUser(userId: 'clinic-1', role: 'Clinic');
      await svc.syncAppIconBadge(
        role: 'Clinic',
        userId: 'clinic-1',
        clinicId: 'clinic-1',
        force: true,
      );
      expect(badge.currentCount, 3);

      // Admin sees ONLY 1 unread (a-2 is read)
      await SessionService().saveSession(token: 't4', role: 'Admin', userId: 'admin-1');
      svc.seedNotificationsForTesting(mixedNotifications);
      await badge.setActiveUser(userId: 'admin-1', role: 'Admin');
      await svc.syncAppIconBadge(role: 'Admin', userId: 'admin-1', force: true);
      expect(badge.currentCount, 1);
    });

    test('10. Doctor and Clinic entity-ID aliases update badge accurately without cross-account bleed', () async {
      final badge = AppBadgeService();

      // Doctor logs in with users.id = 'auth-user-doc-1' while dentist record id = 'dentist-entity-1'
      await badge.setActiveUser(
        userId: 'auth-user-doc-1',
        role: 'Dentist',
        aliasUserIds: const ['dentist-entity-1'],
      );

      // Update keyed by dentist entity ID must succeed (previously dropped!)
      await badge.updateBadgeCount(4, userId: 'dentist-entity-1', role: 'Dentist', force: true);
      expect(badge.currentCount, 4);
      expect(appliedCounts.last, 4);

      // Background push addressed to dentist entity ID must also succeed
      final bgCount = await badge.handleBackgroundPushBadge({
        'recipientRole': 'Dentist',
        'recipientId': 'dentist-entity-1',
        'unreadCount': '5',
      });
      expect(bgCount, 5);
      expect(appliedCounts.last, 5);

      // Foreign doctor entity ID must still be strictly rejected
      await badge.updateBadgeCount(9, userId: 'dentist-other-99', role: 'Dentist', force: true);
      expect(badge.currentCount, 5);

      // Switching to a Clinic account clears old doctor aliases and accepts clinic entity ID
      await badge.setActiveUser(
        userId: 'auth-user-clinic-1',
        role: 'Clinic',
        aliasUserIds: const ['clinic-entity-1'],
      );
      expect(badge.currentCount, 0);
      await badge.updateBadgeCount(2, userId: 'clinic-entity-1', role: 'Clinic', force: true);
      expect(badge.currentCount, 2);

      // Old doctor entity ID must be rejected after switch
      await badge.updateBadgeCount(7, userId: 'dentist-entity-1', role: 'Dentist', force: true);
      expect(badge.currentCount, 2);
    });
  });
}
