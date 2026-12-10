import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/app_badge_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/dentist/presentation/widgets/doctor_active_devices_section.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AppBadgeService().debugNativeUpdateOverride = (_) async {};
    AppBadgeService().debugCancelAllNotificationsOverride = () async {};
    SessionService().resetInMemoryCacheForTest();
  });

  tearDown(() async {
    ApiService.debugFetchActiveSessionsOverride = null;
    ApiService.debugLogoutCurrentDeviceOverride = null;
    ApiService.debugRevokeDeviceSessionOverride = null;
    ApiService.debugLogoutAllDevicesOverride = null;
    ApiService.debugRefreshAuthTokenOverride = null;
    AppBadgeService().debugNativeUpdateOverride = null;
    AppBadgeService().debugCancelAllNotificationsOverride = null;
    SessionService().resetInMemoryCacheForTest();
  });

  test('1. SessionService persists stable deviceId across logouts & revokes only current device on logout', () async {
    String? loggedOutSessionId;
    ApiService.debugLogoutCurrentDeviceOverride = ({String? sessionId}) async {
      loggedOutSessionId = sessionId;
      return {'success': true, 'revoked': true};
    };

    final devId1 = await SessionService().getOrCreateDeviceId();
    expect(devId1.startsWith('dev_'), isTrue);

    await SessionService().saveSession(
      token: 'jwt_dev_1',
      refreshToken: 'refresh_dev_1',
      sessionId: 'sid_device_1',
      role: 'Dentist',
      userId: 'doc_user_1',
      name: 'Dr. Alice',
    );
    expect(SessionService().currentSession?.sessionId, 'sid_device_1');

    // Logout revokes ONLY current device session ID and preserves deviceId
    await SessionService().clearSession();
    expect(loggedOutSessionId, 'sid_device_1');
    expect(SessionService().currentSession, isNull);

    final devIdAfterLogout = await SessionService().getOrCreateDeviceId();
    expect(devIdAfterLogout, devId1);
  });

  test('2. Refresh receiving 401 SESSION_REVOKED clears local session cleanly', () async {
    ApiService.debugRefreshAuthTokenOverride = (_) async => {
          'success': false,
          'statusCode': 401,
          'code': 'SESSION_REVOKED',
          'message': 'This device session was logged out.',
        };

    await SessionService().saveSession(
      token: 'jwt_revoked',
      refreshToken: 'rt_revoked',
      sessionId: 'sid_revoked',
      role: 'Dentist',
      userId: 'doc_user_1',
    );

    final result = await SessionService().refreshAccessTokenIfNeeded(force: true);
    expect(result, isNull);
    expect(SessionService().currentSession, isNull);
  });

  testWidgets('3. DoctorActiveDevicesSection displays active devices, remotely logs out a single device, and supports logout-all', (tester) async {
    final activeSessions = <Map<String, dynamic>>[
      {
        'id': 'sid_phone',
        'deviceId': 'dev_phone',
        'deviceName': 'Samsung Galaxy S24',
        'deviceType': 'mobile',
        'platform': 'android',
        'isCurrentDevice': true,
        'lastActiveAt': DateTime.now().toIso8601String(),
      },
      {
        'id': 'sid_laptop',
        'deviceId': 'dev_laptop',
        'deviceName': 'Chrome on Windows',
        'deviceType': 'desktop',
        'platform': 'windows',
        'isCurrentDevice': false,
        'lastActiveAt': DateTime.now().subtract(const Duration(minutes: 15)).toIso8601String(),
      },
    ];

    String? revokedSid;
    bool loggedOutAllCalled = false;
    bool currentSignedOutCallback = false;

    ApiService.debugFetchActiveSessionsOverride = () async => {
          'success': true,
          'count': activeSessions.length,
          'sessions': List<Map<String, dynamic>>.from(activeSessions),
        };
    ApiService.debugRevokeDeviceSessionOverride = ({required String sessionId}) async {
      revokedSid = sessionId;
      activeSessions.removeWhere((s) => s['id'] == sessionId);
      return {'success': true, 'sessionId': sessionId, 'revokedCurrentDevice': false};
    };
    ApiService.debugLogoutAllDevicesOverride = ({bool keepCurrent = false}) async {
      loggedOutAllCalled = true;
      activeSessions.clear();
      return {'success': true, 'revokedCount': 1};
    };

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DoctorActiveDevicesSection(
                onCurrentDeviceLoggedOut: () => currentSignedOutCallback = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ACTIVE DEVICES'), findsOneWidget);
    expect(find.text('Samsung Galaxy S24'), findsOneWidget);
    expect(find.text('Chrome on Windows'), findsOneWidget);
    expect(find.text('This device'), findsOneWidget);
    expect(find.byKey(const Key('active_devices_count_badge')), findsOneWidget);

    // Remotely log out the Windows laptop -> laptop disappears, current phone stays logged in!
    await tester.tap(find.byKey(const Key('active_device_logout_sid_laptop')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_revoke_device_sid_laptop')));
    await tester.pumpAndSettle();

    expect(revokedSid, 'sid_laptop');
    expect(find.text('Chrome on Windows'), findsNothing);
    expect(find.text('Samsung Galaxy S24'), findsOneWidget);
    expect(currentSignedOutCallback, isFalse);

    // Tap "Log out from all devices" -> confirms & signs out current device too
    await tester.tap(find.byKey(const Key('active_devices_logout_all_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_logout_all_devices_btn')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    expect(loggedOutAllCalled, isTrue);
    expect(currentSignedOutCallback, isTrue);
  });

  testWidgets('4. DoctorActiveDevicesSection fails safely on 503 SESSION_STORE_UNAVAILABLE and has zero overflow on 320px/360px/1280px', (tester) async {
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // Fail-safe pre-Migration-10 state
    ApiService.debugFetchActiveSessionsOverride = () async => {
          'success': false,
          'statusCode': 503,
          'code': 'SESSION_STORE_UNAVAILABLE',
          'message': 'Active devices list is unavailable until database Migration 10 is applied.',
        };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: DoctorActiveDevicesSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('active_devices_error_state')), findsOneWidget);
    expect(find.textContaining('Migration 10'), findsOneWidget);

    // Responsive check with populated devices across mobile & desktop
    ApiService.debugFetchActiveSessionsOverride = () async => {
          'success': true,
          'count': 2,
          'sessions': [
            {
              'id': 'sid_1',
              'deviceId': 'd1',
              'deviceName': 'Very Long Android Smartphone Device Name Pro Max',
              'deviceType': 'mobile',
              'platform': 'android',
              'isCurrentDevice': true,
              'lastActiveAt': DateTime.now().toIso8601String(),
            },
            {
              'id': 'sid_2',
              'deviceId': 'd2',
              'deviceName': 'Web Browser on Windows Desktop',
              'deviceType': 'web',
              'platform': 'web',
              'isCurrentDevice': false,
              'lastActiveAt': DateTime.now().subtract(const Duration(hours: 2)).toIso8601String(),
            },
          ],
        };

    for (final size in const [Size(320, 640), Size(360, 800), Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: DoctorActiveDevicesSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow at $size');
    }
  });
}
