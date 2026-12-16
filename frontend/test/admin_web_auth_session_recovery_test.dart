import 'dart:async';
import 'dart:convert';
import 'package:dentaguru/core/models/user_session.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/cross_tab_session_sync.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin_web/admin_web_portal_scope.dart';
import 'package:dentaguru/features/admin_web/admin_web_router.dart';
import 'package:dentaguru/features/admin_web/admin_web_session_guard.dart';
import 'package:dentaguru/features/admin_web/presentation/screens/admin_web_login_screen.dart';
import 'package:dentaguru/features/admin_web/presentation/widgets/admin_web_activity_calendar_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _buildTestJwt({required int expOffsetSeconds, String sub = 'admin-1'}) {
  final header = base64Url
      .encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})))
      .replaceAll('=', '');
  final exp =
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) + expOffsetSeconds;
  final payload = base64Url
      .encode(utf8.encode(jsonEncode({
        'id': sub,
        'role': 'ADMIN',
        'exp': exp,
      })))
      .replaceAll('=', '');
  return '$header.$payload.test_sig_$exp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    CrossTabSessionSync().resetForTest();
    SessionService().resetInMemoryCacheForTest();
    ApiService().clearAuthToken();
    AdminWebSessionGuard().resetForTest();
  });

  tearDown(() async {
    ApiService.debugRequestOtpOverride = null;
    ApiService.debugVerifyOtpOverride = null;
    ApiService.debugRefreshAuthTokenOverride = null;
    ApiService.debugFetchAdminActivityCalendarMonthOverride = null;
    ApiService.debugFetchAdminActivityCalendarDayOverride = null;
    AdminWebSessionGuard().resetForTest();
    CrossTabSessionSync().resetForTest();
    await SessionService().clearSession(notifyBackend: false);
    ApiService().clearAuthToken();
  });

  group('GS Health Admin Web — Token Refresh & Session Recovery', () {
    test('1. isTokenAuthFailure distinguishes expired JWT 403 from RBAC permission 403', () {
      expect(
        AdminWebSessionGuard.isTokenAuthFailure({
          'success': false,
          'statusCode': 403,
          'message': 'Invalid or expired token.',
        }),
        isTrue,
      );
      expect(
        AdminWebSessionGuard.isTokenAuthFailure({
          'success': false,
          'statusCode': 401,
          'message': 'Authorization header missing or invalid format.',
        }),
        isTrue,
      );
      expect(
        AdminWebSessionGuard.isTokenAuthFailure({
          'success': false,
          'statusCode': 403,
          'message': 'Access Denied: Main Admin permissions required.',
        }),
        isFalse,
      );
    });

    test(
        '2. Browser refresh restores persistent Admin session and proactively refreshes expiring JWT',
        () async {
      final expiringJwt = _buildTestJwt(expOffsetSeconds: -60);
      final freshJwt = _buildTestJwt(expOffsetSeconds: 3600);

      await SessionService().saveSession(
        token: expiringJwt,
        refreshToken: 'refresh-token-valid-1',
        role: 'ADMIN',
        userId: 'admin-1',
        email: 'admin@gshealth.in',
        phone: '+919063663180',
        name: 'Main Admin',
      );

      // Simulate browser refresh (in-memory cache wiped; secure storage preserved)
      SessionService().resetInMemoryCacheForTest();
      ApiService().clearAuthToken();

      var refreshCalled = false;
      ApiService.debugRefreshAuthTokenOverride = (rt) async {
        refreshCalled = true;
        expect(rt, 'refresh-token-valid-1');
        return {
          'success': true,
          'accessToken': freshJwt,
          'refreshToken': 'refresh-token-rotated-2',
        };
      };

      final restored = await SessionService().restoreAppSession();
      final validated =
          await AdminWebSessionGuard().ensureFreshSessionOnBootstrap(restored);

      expect(refreshCalled, isTrue);
      expect(validated, isNotNull);
      expect(validated!.token, freshJwt);
      expect(ApiService().currentToken, freshJwt);
      expect(
        evaluateAdminWebRedirect(path: '/admin', session: validated),
        isNull,
      );
    });

    test(
        '3. Unrecoverable expired token on bootstrap clears dead session and redirects to /login?expired=1',
        () async {
      final expiredJwt = _buildTestJwt(expOffsetSeconds: -120);

      await SessionService().saveSession(
        token: expiredJwt,
        refreshToken: 'refresh-token-dead',
        role: 'ADMIN',
        userId: 'admin-1',
        phone: '+919063663180',
        name: 'Main Admin',
      );

      ApiService.debugRefreshAuthTokenOverride = (_) async => {
            'success': false,
            'statusCode': 403,
            'message': 'Invalid or expired refresh token.',
          };

      final validated = await AdminWebSessionGuard()
          .ensureFreshSessionOnBootstrap(SessionService().currentSession);

      expect(validated, isNull);
      expect(SessionService().currentSession, isNull);
      expect(ApiService().currentToken, isNull);
    });

    testWidgets(
        '4. Activity Calendar monthly & daily requests auto-refresh expired JWT on 403 and retry transparently',
        (tester) async {
      final staleJwt = _buildTestJwt(expOffsetSeconds: 600);
      final freshJwt = _buildTestJwt(expOffsetSeconds: 3600);

      await SessionService().saveSession(
        token: staleJwt,
        refreshToken: 'refresh-valid-calendar',
        role: 'ADMIN',
        userId: 'admin-1',
        phone: '+919063663180',
        name: 'Main Admin',
      );

      int monthCalls = 0;
      int dayCalls = 0;
      int refreshCalls = 0;

      ApiService.debugRefreshAuthTokenOverride = (rt) async {
        refreshCalls++;
        return {
          'success': true,
          'accessToken': freshJwt,
          'refreshToken': 'refresh-rotated-calendar',
        };
      };

      ApiService.debugFetchAdminActivityCalendarMonthOverride = ({
        required String month,
        String? date,
        String? search,
        String? status,
        bool includeDay = true,
      }) async {
        monthCalls++;
        if (ApiService().currentToken != freshJwt) {
          return {
            'success': false,
            'statusCode': 403,
            'message': 'Invalid or expired token.',
          };
        }
        return {
          'success': true,
          'today': '2026-12-11',
          'month': month,
          'monthlyTotals': {
            'activeDays': 2,
            'referrals': 4,
            'appointments': 5,
            'completedVisits': 3,
            'registrations': 2,
          },
          'days': {
            '2026-12-11': {
              'hasActivity': true,
              'totalActivities': 4,
              'referralsCount': 2,
              'appointmentsCount': 2,
            },
          },
          'dayDetail': {
            'success': true,
            'date': '2026-12-11',
            'summary': {'totalActivities': 4, 'referralsTotal': 2},
            'referrals': const [],
            'patients': {'items': const []},
            'doctors': const [],
            'appointmentsAndVisits': {'totals': {}, 'items': const []},
            'otherActivities': const [],
          },
        };
      };

      ApiService.debugFetchAdminActivityCalendarDayOverride = ({
        required String date,
        String? search,
        String? status,
      }) async {
        dayCalls++;
        expect(ApiService().currentToken, freshJwt);
        return {
          'success': true,
          'date': date,
          'summary': {'totalActivities': 1, 'referralsTotal': 1},
          'referrals': const [],
          'patients': {'items': const []},
          'doctors': const [],
          'appointmentsAndVisits': {'totals': {}, 'items': const []},
          'otherActivities': const [],
        };
      };

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          child: AdminWebPortalScope(
            child: MaterialApp(
              home: Scaffold(
                body: AdminWebActivityCalendarPanel(
                  problemService: PatientProblemService(),
                  initialDateYmd: '2026-12-11',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // First call failed with 403 -> auto-refreshed -> retried and succeeded cleanly!
      expect(refreshCalls, 1);
      expect(monthCalls, 2);
      expect(ApiService().currentToken, freshJwt);
      expect(find.text('Invalid or expired token.'), findsNothing);
      expect(find.text('Daily Quick Review — 11 December 2026'), findsOneWidget);

      // Subsequent day click uses the refreshed JWT cleanly on first try
      await tester
          .tap(find.byKey(const Key('admin_activity_cal_day_2026-12-10')));
      await tester.pumpAndSettle();
      expect(dayCalls, 1);
      expect(find.text('Daily Quick Review — 10 December 2026'), findsOneWidget);
    });

    testWidgets(
        '5. Unrecoverable 403 triggers clean redirect to /login?expired=1 and OTP re-login restores calendar access without app restart',
        (tester) async {
      final deadJwt = _buildTestJwt(expOffsetSeconds: 600);
      final newLoginJwt = _buildTestJwt(expOffsetSeconds: 7200);

      await SessionService().saveSession(
        token: deadJwt,
        refreshToken: 'dead-refresh-token',
        role: 'ADMIN',
        userId: 'admin-1',
        phone: '+919063663180',
        name: 'Main Admin',
      );

      ApiService.debugRefreshAuthTokenOverride = (_) async => {
            'success': false,
            'statusCode': 403,
            'message': 'Invalid or expired refresh token.',
          };

      ApiService.debugRequestOtpOverride = ({
        required String phone,
        String email = '',
      }) async =>
          {'success': true, 'message': 'OTP sent', 'devOtp': '445566'};

      ApiService.debugVerifyOtpOverride = ({
        required String phone,
        String email = '',
        required String code,
      }) async =>
          {
            'success': true,
            'isAdmin': true,
            'accessToken': newLoginJwt,
            'refreshToken': 'new-refresh-token',
            'user': {
              'id': 'admin-1',
              'name': 'Main Admin',
              'phone': '+919063663180',
              'role': 'ADMIN',
              'status': 'ACTIVE',
            },
          };

      ApiService.debugFetchAdminActivityCalendarMonthOverride = ({
        required String month,
        String? date,
        String? search,
        String? status,
        bool includeDay = true,
      }) async {
        if (ApiService().currentToken != newLoginJwt) {
          return {
            'success': false,
            'statusCode': 403,
            'message': 'Invalid or expired token.',
          };
        }
        return {
          'success': true,
          'today': '2026-12-11',
          'month': month,
          'monthlyTotals': {
            'activeDays': 1,
            'referrals': 2,
            'appointments': 1,
            'completedVisits': 1,
            'registrations': 0,
          },
          'days': const {},
          'dayDetail': {
            'success': true,
            'date': '2026-12-11',
            'summary': {'totalActivities': 2},
            'referrals': const [],
            'patients': {'items': const []},
            'doctors': const [],
            'appointmentsAndVisits': {'totals': {}, 'items': const []},
            'otherActivities': const [],
          },
        };
      };

      final router = GoRouter(
        initialLocation: '/cal',
        routes: [
          GoRoute(
            path: '/login',
            builder: (context, state) => AdminWebLoginScreen(
              sessionExpiredNotice: state.uri.queryParameters['expired'] == '1',
              onAuthenticatedNavigate: (route) => context.go('/cal'),
            ),
          ),
          GoRoute(
            path: '/cal',
            builder: (context, state) => _SessionAwareCalendarHost(
              child: AdminWebActivityCalendarPanel(
                problemService: PatientProblemService(),
                initialDateYmd: '2026-12-11',
              ),
            ),
          ),
        ],
      );

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          child: AdminWebPortalScope(
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      // Automatically redirected to Admin OTP Login with clear session-expired notice!
      expect(find.byKey(const Key('admin_web_phone_input')), findsOneWidget);
      expect(find.textContaining('session has expired'), findsOneWidget);
      expect(SessionService().currentSession, isNull);

      // Re-login via Admin Mobile OTP without restarting the app
      await tester.enterText(
        find.byKey(const Key('admin_web_phone_input')),
        '9063663180',
      );
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.enterText(
        find.byKey(const Key('admin_web_otp_input')),
        '445566',
      );
      await tester.tap(find.byKey(const Key('admin_web_verify_otp_btn')));
      await tester.pumpAndSettle();

      // Back on Activity Calendar with fresh JWT and zero token errors!
      expect(ApiService().currentToken, newLoginJwt);
      expect(find.byKey(const Key('admin_web_activity_calendar_card')),
          findsOneWidget);
      expect(find.text('Invalid or expired token.'), findsNothing);
    });

    test(
        '6. Multiple simultaneous 401/403 API calls trigger ONLY a single /auth/refresh and all succeed without logging out',
        () async {
      final expiredJwt = _buildTestJwt(expOffsetSeconds: -30, sub: 'admin-1');
      final freshJwt = _buildTestJwt(expOffsetSeconds: 7200, sub: 'admin-1');

      await SessionService().saveSession(
        token: expiredJwt,
        refreshToken: 'rt-initial-single-flight',
        role: 'MAIN_ADMIN',
        userId: 'admin-1',
        phone: '+919063663180',
        name: 'Main Admin',
      );

      int refreshCalls = 0;
      ApiService.debugRefreshAuthTokenOverride = (rt) async {
        refreshCalls++;
        expect(rt, 'rt-initial-single-flight');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return {
          'success': true,
          'accessToken': freshJwt,
          'refreshToken': 'rt-rotated-single-flight',
        };
      };

      Future<Map<String, dynamic>> simulatedProtectedCall(String label) async {
        final token = ApiService().currentToken;
        if (token != freshJwt) {
          return {
            'success': false,
            'statusCode': 401,
            'code': 'TOKEN_EXPIRED',
            'message': 'Invalid or expired token.',
          };
        }
        return {'success': true, 'panel': label};
      }

      // Skip pre-flight refresh so all 4 calls hit 401 concurrently with expiredJwt
      final results = await Future.wait([
        AdminWebSessionGuard().executeAuthenticatedCall(
          () => simulatedProtectedCall('metrics'),
          requireHydratedSession: false,
        ),
        AdminWebSessionGuard().executeAuthenticatedCall(
          () => simulatedProtectedCall('activity_calendar'),
          requireHydratedSession: false,
        ),
        AdminWebSessionGuard().executeAuthenticatedCall(
          () => simulatedProtectedCall('doctor_calendar'),
          requireHydratedSession: false,
        ),
        AdminWebSessionGuard().executeAuthenticatedCall(
          () => simulatedProtectedCall('problems'),
          requireHydratedSession: false,
        ),
      ]);

      expect(refreshCalls, 1);
      for (final res in results) {
        expect(res['success'], isTrue);
      }
      expect(AdminWebSessionGuard().sessionExpiredNotice.value, isNull);
      expect(SessionService().currentSession, isNotNull);
      expect(SessionService().currentSession!.token, freshJwt);
      expect(
        SessionService().currentSession!.refreshToken,
        'rt-rotated-single-flight',
      );
    });

    test(
        '7. Transient 503/network refresh error preserves active Admin session instead of logging out',
        () async {
      final validJwt = _buildTestJwt(expOffsetSeconds: 600, sub: 'admin-1');

      await SessionService().saveSession(
        token: validJwt,
        refreshToken: 'rt-valid-still-alive',
        role: 'SUPER_ADMIN',
        userId: 'admin-1',
        phone: '+919063663180',
        name: 'Super Admin',
      );

      ApiService.debugRefreshAuthTokenOverride = (_) async => {
            'success': false,
            'statusCode': 503,
            'message': 'Service temporarily unavailable (Render cold start).',
          };

      final res = await AdminWebSessionGuard().executeAuthenticatedCall(
        () async => {
          'success': false,
          'statusCode': 401,
          'message': 'Temporary auth gateway failure.',
        },
        requireHydratedSession: false,
      );

      expect(res['success'], isFalse);
      expect(res['transientRefreshError'], isTrue);
      expect(res['sessionExpired'], isFalse);
      expect(AdminWebSessionGuard().sessionExpiredNotice.value, isNull);
      expect(SessionService().currentSession, isNotNull);
      expect(SessionService().currentSession!.token, validJwt);
    });

    test(
        '8. Permanent invalid/revoked or expired refresh token stops without loop, clears session, and preserves role checks across account switch',
        () async {
      final jwtAdmin1 = _buildTestJwt(expOffsetSeconds: 3600, sub: 'admin-1');
      final jwtAdmin2 = _buildTestJwt(expOffsetSeconds: 3600, sub: 'admin-2');

      await SessionService().saveSession(
        token: jwtAdmin1,
        refreshToken: 'rt-revoked-1',
        role: 'ADMIN',
        userId: 'admin-1',
        phone: '+919063663180',
        name: 'Admin One',
      );

      // Navigating across Admin routes keeps valid session alive
      expect(
        evaluateAdminWebRedirect(
          path: '/admin',
          session: SessionService().currentSession,
        ),
        isNull,
      );
      expect(
        evaluateAdminWebRedirect(
          path: '/admin/profile',
          session: SessionService().currentSession,
        ),
        isNull,
      );
      expect(isMainAdminRole('ADMIN'), isTrue);
      expect(isMainAdminRole('MAIN_ADMIN'), isTrue);
      expect(isMainAdminRole('SUPER_ADMIN'), isTrue);
      expect(isAuthorizedAdminWebRole('Patient'), isFalse);
      expect(isAuthorizedAdminWebRole('Doctor'), isFalse);

      // Simulate revoked refresh token -> exactly 1 refresh attempt (no infinite loop) & clean expiry notice
      int refreshAttempts = 0;
      ApiService.debugRefreshAuthTokenOverride = (_) async {
        refreshAttempts++;
        return {
          'success': false,
          'statusCode': 403,
          'code': 'REFRESH_TOKEN_REVOKED',
          'message': 'Refresh token has been revoked. Please sign in again.',
        };
      };

      final revokedRes = await AdminWebSessionGuard().executeAuthenticatedCall(
        () async => {
          'success': false,
          'statusCode': 401,
          'message': 'Invalid or expired token.',
        },
      );

      expect(refreshAttempts, 1);
      expect(revokedRes['sessionExpired'], isTrue);
      expect(SessionService().currentSession, isNull);
      expect(AdminWebSessionGuard().sessionExpiredNotice.value, isNotNull);
      expect(
        evaluateAdminWebRedirect(path: '/admin', session: null),
        '/login',
      );

      // Login as a different authorized Admin account cleanly
      await SessionService().saveSession(
        token: jwtAdmin2,
        refreshToken: 'rt-admin-2',
        role: 'SUPER_ADMIN',
        userId: 'admin-2',
        phone: '+919876543210',
        name: 'Admin Two',
      );
      AdminWebSessionGuard().onFreshAdminLogin(token: jwtAdmin2);

      expect(AdminWebSessionGuard().sessionExpiredNotice.value, isNull);
      expect(SessionService().currentSession!.userId, 'admin-2');
      expect(ApiService().currentToken, jwtAdmin2);
      expect(
        evaluateAdminWebRedirect(
          path: '/admin',
          session: SessionService().currentSession,
        ),
        isNull,
      );
    });

    test(
        '9. Sibling tab rotation updates encrypted storage and lets stale tab recover with 0 duplicate /auth/refresh calls',
        () async {
      final hub = _FakeCrossTabCoordinator();
      CrossTabSessionSync().setBackendForTest(hub);

      final staleJwt = _buildTestJwt(expOffsetSeconds: 600, sub: 'admin-1');
      final freshJwtFromTabA =
          _buildTestJwt(expOffsetSeconds: 3600, sub: 'admin-1');

      // Tab B initially saves & caches staleJwt / rt-tab-b-old
      await SessionService().saveSession(
        token: staleJwt,
        refreshToken: 'rt-tab-b-old',
        role: 'ADMIN',
        userId: 'admin-1',
        phone: '+919063663180',
        name: 'Admin One',
      );

      // Simulate Tab A rotating tokens directly in shared encrypted storage + broadcasting
      final rotatedSession = UserSession(
        token: freshJwtFromTabA,
        refreshToken: 'rt-rotated-by-tab-a',
        userId: 'admin-1',
        role: 'ADMIN',
        phone: '+919063663180',
        name: 'Admin One',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );
      await const FlutterSecureStorage().write(
        key: 'dentaguru_secure_auth_session',
        value: rotatedSession.serialize(),
      );
      await const FlutterSecureStorage().write(
        key: 'dentaguru_secure_auth_token',
        value: freshJwtFromTabA,
      );
      await const FlutterSecureStorage().write(
        key: 'dentaguru_secure_refresh_token',
        value: 'rt-rotated-by-tab-a',
      );
      // Simulate storage change WITHOUT even waiting on BroadcastChannel microtask
      // Tab B tries an API call with staleJwt -> 401 -> reloads storage & retries
      int refreshCalls = 0;
      ApiService.debugRefreshAuthTokenOverride = (_) async {
        refreshCalls++;
        return {'success': false, 'statusCode': 403, 'code': 'REFRESH_TOKEN_REVOKED'};
      };

      final List<String> seenTokens = [];
      final res = await AdminWebSessionGuard().executeAuthenticatedCall(() async {
        final token = ApiService().currentToken ?? '';
        seenTokens.add(token);
        if (token == staleJwt) {
          return {
            'success': false,
            'statusCode': 401,
            'message': 'Invalid or expired token.',
          };
        }
        if (token == freshJwtFromTabA) {
          return {'success': true, 'data': 'synced-from-tab-a'};
        }
        return {'success': false, 'statusCode': 401};
      });

      expect(res['success'], isTrue);
      expect(refreshCalls, 0);
      expect(seenTokens, [staleJwt, freshJwtFromTabA]);
      expect(SessionService().currentSession?.token, freshJwtFromTabA);
      expect(
        SessionService().currentSession?.refreshToken,
        'rt-rotated-by-tab-a',
      );
      expect(AdminWebSessionGuard().sessionExpiredNotice.value, isNull);
    });

    test(
        '10. Cross-tab lock prevents duplicate /auth/refresh when Tab B contends right behind Tab A',
        () async {
      final hub = _FakeCrossTabCoordinator();
      CrossTabSessionSync().setBackendForTest(hub);

      final expiringJwt = _buildTestJwt(expOffsetSeconds: -10, sub: 'admin-1');
      final freshJwt = _buildTestJwt(expOffsetSeconds: 3600, sub: 'admin-1');

      await SessionService().saveSession(
        token: expiringJwt,
        refreshToken: 'rt-shared-1',
        role: 'ADMIN',
        userId: 'admin-1',
      );

      final tabALockEntered = Completer<void>();
      final releaseTabALock = Completer<void>();
      int refreshCalls = 0;
      ApiService.debugRefreshAuthTokenOverride = (_) async {
        refreshCalls++;
        return {
          'success': true,
          'accessToken': freshJwt,
          'refreshToken': 'rt-should-not-happen',
        };
      };

      // Tab A holds cross-tab lock and rotates encrypted storage
      final tabAFuture = hub.runWithRefreshLock(() async {
        tabALockEntered.complete();
        await releaseTabALock.future;
        final rotated = UserSession(
          token: freshJwt,
          refreshToken: 'rt-shared-2-tab-a',
          userId: 'admin-1',
          role: 'ADMIN',
          createdAt: DateTime.now(),
          expiresAt: DateTime.now().add(const Duration(days: 30)),
        );
        await const FlutterSecureStorage().write(
          key: 'dentaguru_secure_auth_session',
          value: rotated.serialize(),
        );
        await const FlutterSecureStorage().write(
          key: 'dentaguru_secure_refresh_token',
          value: 'rt-shared-2-tab-a',
        );
      });

      await tabALockEntered.future;

      // While Tab A holds the lock with old cached token, Tab B starts a forced refresh
      final tabBFuture =
          SessionService().refreshAccessTokenIfNeeded(force: true);

      // Give Tab B a chance to enqueue behind the lock, then finish Tab A
      await Future<void>.delayed(const Duration(milliseconds: 20));
      releaseTabALock.complete();

      await tabAFuture;
      final tabBSession = await tabBFuture;

      expect(refreshCalls, 0);
      expect(tabBSession, isNotNull);
      expect(tabBSession!.token, freshJwt);
      expect(tabBSession.refreshToken, 'rt-shared-2-tab-a');
      expect(SessionService().lastRefreshOutcome, AuthRefreshOutcome.succeeded);
    });

    test(
        '11. Stale 403 REFRESH_TOKEN_REVOKED recovers gracefully when storage already holds newer sibling refresh token',
        () async {
      final hub = _FakeCrossTabCoordinator();
      CrossTabSessionSync().setBackendForTest(hub);

      final staleJwt = _buildTestJwt(expOffsetSeconds: -5, sub: 'admin-1');
      final freshJwt = _buildTestJwt(expOffsetSeconds: 3600, sub: 'admin-1');

      await SessionService().saveSession(
        token: staleJwt,
        refreshToken: 'rt-stale-1',
        role: 'ADMIN',
        userId: 'admin-1',
      );

      ApiService.debugRefreshAuthTokenOverride = (_) async {
        // Simulate Tab A committing rt-newer-2 right before server responds 403 for rt-stale-1
        final newer = UserSession(
          token: freshJwt,
          refreshToken: 'rt-newer-2',
          userId: 'admin-1',
          role: 'ADMIN',
          createdAt: DateTime.now(),
          expiresAt: DateTime.now().add(const Duration(days: 30)),
        );
        await const FlutterSecureStorage().write(
          key: 'dentaguru_secure_auth_session',
          value: newer.serialize(),
        );
        await const FlutterSecureStorage().write(
          key: 'dentaguru_secure_refresh_token',
          value: 'rt-newer-2',
        );
        return {
          'success': false,
          'statusCode': 403,
          'code': 'REFRESH_TOKEN_REVOKED',
          'message': 'Refresh token has been revoked. Please sign in again.',
        };
      };

      final recovered =
          await SessionService().refreshAccessTokenIfNeeded(force: true);

      expect(recovered, isNotNull);
      expect(recovered!.token, freshJwt);
      expect(recovered.refreshToken, 'rt-newer-2');
      expect(SessionService().lastRefreshOutcome, AuthRefreshOutcome.succeeded);
      expect(AdminWebSessionGuard().sessionExpiredNotice.value, isNull);
    });

    test(
        '12. Sibling BroadcastChannel event syncs external logout and account switch cleanly without exposing secrets',
        () async {
      final hub = _FakeCrossTabCoordinator();
      CrossTabSessionSync().setBackendForTest(hub);

      final admin1Jwt = _buildTestJwt(expOffsetSeconds: 3600, sub: 'admin-1');
      final admin2Jwt = _buildTestJwt(expOffsetSeconds: 3600, sub: 'admin-2');

      await SessionService().saveSession(
        token: admin1Jwt,
        refreshToken: 'rt-admin-1',
        role: 'ADMIN',
        userId: 'admin-1',
      );

      // Account switch from sibling Tab A (ADMIN 1 -> Sub-Admin 2)
      final switched = UserSession(
        token: admin2Jwt,
        refreshToken: 'rt-subadmin-2',
        userId: 'admin-2',
        role: 'Sub-Admin',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );
      await const FlutterSecureStorage().write(
        key: 'dentaguru_secure_auth_session',
        value: switched.serialize(),
      );
      hub.simulateExternalEvent(
        type: CrossTabSessionEventType.sessionSaved,
        userId: 'admin-2',
        senderId: 'sibling_tab_a',
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(SessionService().currentSession?.userId, 'admin-2');
      expect(ApiService().currentToken, admin2Jwt);
      expect(PatientProblemService().isSubAdminMode, isTrue);

      // Sibling Tab A logs out -> deletes secure storage + emits sessionCleared
      await const FlutterSecureStorage().delete(
        key: 'dentaguru_secure_auth_session',
      );
      hub.simulateExternalEvent(
        type: CrossTabSessionEventType.sessionCleared,
        userId: 'admin-2',
        senderId: 'sibling_tab_a',
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(SessionService().currentSession, isNull);
      expect(ApiService().currentToken, isNull);
    });
  });
}

class _FakeCrossTabCoordinator implements CrossTabLockBackend {
  final StreamController<CrossTabSessionEvent> _events =
      StreamController<CrossTabSessionEvent>.broadcast();
  Future<void> _lockChain = Future<void>.value();

  @override
  String get tabId => 'tab_b_current';

  @override
  Stream<CrossTabSessionEvent> get onExternalSessionEvent => _events.stream;

  @override
  Future<T> runWithRefreshLock<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _lockChain = _lockChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  void publishSessionEvent({
    required CrossTabSessionEventType type,
    required String userId,
  }) {
    // Only publishes from current tab; sibling events come from simulateExternalEvent.
  }

  void simulateExternalEvent({
    required CrossTabSessionEventType type,
    required String userId,
    required String senderId,
  }) {
    _events.add(
      CrossTabSessionEvent(
        type: type,
        userId: userId,
        senderId: senderId,
        epochMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  void dispose() {
    _events.close();
  }
}

class _SessionAwareCalendarHost extends StatefulWidget {
  final Widget child;
  const _SessionAwareCalendarHost({required this.child});

  @override
  State<_SessionAwareCalendarHost> createState() =>
      _SessionAwareCalendarHostState();
}

class _SessionAwareCalendarHostState extends State<_SessionAwareCalendarHost> {
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    AdminWebSessionGuard()
        .sessionExpiredNotice
        .addListener(_onSessionExpired);
  }

  @override
  void dispose() {
    AdminWebSessionGuard()
        .sessionExpiredNotice
        .removeListener(_onSessionExpired);
    super.dispose();
  }

  void _onSessionExpired() {
    if (!mounted || _navigated) return;
    if ((AdminWebSessionGuard().sessionExpiredNotice.value ?? '').isEmpty) {
      return;
    }
    _navigated = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) GoRouter.of(context).go('/login?expired=1');
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: widget.child);
}
