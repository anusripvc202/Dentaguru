import 'dart:convert';
import 'package:dentaguru/core/services/api_service.dart';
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
  });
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
