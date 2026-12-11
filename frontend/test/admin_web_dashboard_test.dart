import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/models/user_session.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin/presentation/screens/admin_dashboard.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_admin_overview.dart';
import 'package:dentaguru/features/admin_web/admin_web_router.dart';
import 'package:dentaguru/features/admin_web/presentation/screens/admin_web_login_screen.dart';
import 'package:dentaguru/features/admin_web/presentation/screens/admin_web_shell_screen.dart';
import 'package:dentaguru/features/admin_web/presentation/widgets/admin_web_overview_panel.dart';

UserSession _buildSession({
  required String role,
  String userId = 'usr-1',
  bool expired = false,
}) {
  final now = DateTime.now();
  return UserSession(
    token: 'jwt-valid-token-$role',
    role: role,
    userId: userId,
    name: 'Test $role',
    phone: '+919000000001',
    createdAt: now.subtract(const Duration(hours: 1)),
    expiresAt: expired
        ? now.subtract(const Duration(minutes: 5))
        : now.add(const Duration(days: 7)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await SessionService().clearSession(notifyBackend: false);
    PatientProblemService().clearSubAdminSession();
    PatientProblemService().setAdminMode(false);
  });

  tearDown(() async {
    ApiService.debugRequestOtpOverride = null;
    ApiService.debugVerifyOtpOverride = null;
    ApiService.debugLoginOverride = null;
    await SessionService().clearSession(notifyBackend: false);
  });

  group('Admin Web Router — Fail-Closed Role Security', () {
    test('1. Unauthenticated and expired sessions are redirected to /login', () {
      expect(evaluateAdminWebRedirect(path: '/', session: null), '/login');
      expect(evaluateAdminWebRedirect(path: '/admin', session: null), '/login');
      expect(evaluateAdminWebRedirect(path: '/sub-admin', session: null), '/login');
      expect(
        evaluateAdminWebRedirect(path: '/admin', session: _buildSession(role: 'ADMIN', expired: true)),
        '/login',
      );
      expect(evaluateAdminWebRedirect(path: '/login', session: null), isNull);
    });

    test('2. Main Admin and Sub-Admin receive strictly scoped portal routes', () {
      final adminSession = _buildSession(role: 'ADMIN');
      final subAdminSession = _buildSession(role: 'Sub-Admin');

      expect(evaluateAdminWebRedirect(path: '/', session: adminSession), '/admin');
      expect(evaluateAdminWebRedirect(path: '/admin', session: adminSession), isNull);
      expect(evaluateAdminWebRedirect(path: '/admin/profile', session: adminSession), isNull);
      expect(evaluateAdminWebRedirect(path: '/login', session: adminSession), '/admin');
      expect(evaluateAdminWebRedirect(path: '/patient', session: adminSession), '/admin');

      expect(evaluateAdminWebRedirect(path: '/', session: subAdminSession), '/sub-admin');
      expect(evaluateAdminWebRedirect(path: '/sub-admin', session: subAdminSession), isNull);
      expect(evaluateAdminWebRedirect(path: '/admin', session: subAdminSession), '/sub-admin');
      expect(evaluateAdminWebRedirect(path: '/admin/profile', session: subAdminSession), '/sub-admin');
      expect(evaluateAdminWebRedirect(path: '/login', session: subAdminSession), '/sub-admin');
    });

    test('3. Patient, Doctor, and Clinic sessions are strictly blocked with /login?denied=role', () {
      for (final blockedRole in const ['Patient', 'Doctor', 'Dentist', 'Clinic', 'clinic_admin']) {
        final session = _buildSession(role: blockedRole);
        expect(evaluateAdminWebRedirect(path: '/', session: session), '/login?denied=role');
        expect(evaluateAdminWebRedirect(path: '/admin', session: session), '/login?denied=role');
        expect(evaluateAdminWebRedirect(path: '/admin/profile', session: session), '/login?denied=role');
        expect(evaluateAdminWebRedirect(path: '/sub-admin', session: session), '/login?denied=role');
      }
    });
  });

  group('Admin Web Login — Mobile OTP-Only Auth, Cooldown & Overflow Safety', () {
    testWidgets('4. Email & Password option is completely removed; Mobile OTP-only login works for Main Admin and enforces resend cooldown', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int otpRequestCount = 0;
      ApiService.debugRequestOtpOverride = ({required String phone, String email = ''}) async {
        otpRequestCount++;
        return {
          'success': true,
          'devOtp': otpRequestCount == 1 ? '123456' : '654321',
        };
      };
      ApiService.debugVerifyOtpOverride = ({
        required String phone,
        String email = '',
        required String code,
        String? role,
        bool autoCreatePatient = false,
        bool forRegistration = false,
      }) async =>
          {
            'success': true,
            'token': 'jwt-main-admin-token',
            'isAdmin': true,
            'user': {
              'id': 'admin-usr-1',
              'name': 'GS Main Admin',
              'email': 'admin@gshealth.in',
              'phone': phone,
              'role': 'Admin',
              'status': 'ACTIVE',
            },
          };

      String? navigatedRoute;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: AdminWebLoginScreen(
              resendCooldownDurationSeconds: 2,
              onAuthenticatedNavigate: (route) => navigatedRoute = route,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Email & Password UI must be completely removed
      expect(find.text('Email & Password'), findsNothing);
      expect(find.byKey(const Key('admin_web_email_input')), findsNothing);
      expect(find.byKey(const Key('admin_web_password_input')), findsNothing);
      expect(find.byKey(const Key('admin_web_auth_tab_1')), findsNothing);

      // Dispatch Mobile OTP
      await tester.enterText(find.byKey(const Key('admin_web_phone_input')), '9000000001');
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(otpRequestCount, 1);
      expect(find.byKey(const Key('admin_web_otp_input')), findsOneWidget);
      // Resend button is in cooldown immediately after sending OTP
      expect(find.text('Resend verification code in 2s'), findsOneWidget);
      await tester.tap(find.byKey(const Key('admin_web_resend_otp_btn')));
      await tester.pump();
      expect(otpRequestCount, 1, reason: 'Resend must be blocked during cooldown');

      // Advance past 2-second cooldown -> Resend becomes active and sends a new code
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Resend verification code'), findsOneWidget);
      await tester.tap(find.byKey(const Key('admin_web_resend_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(otpRequestCount, 2);

      // Verify OTP -> enters /admin
      await tester.enterText(find.byKey(const Key('admin_web_otp_input')), '654321');
      await tester.tap(find.byKey(const Key('admin_web_verify_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(navigatedRoute, '/admin');
      expect(SessionService().currentSession?.role, 'ADMIN');
      expect(tester.takeException(), isNull);
    });

    testWidgets('5. Sub-Admin signs in via Mobile OTP and navigates to /sub-admin', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      ApiService.debugRequestOtpOverride = ({required String phone, String email = ''}) async => {
            'success': true,
            'devOtp': '445566',
          };
      ApiService.debugVerifyOtpOverride = ({
        required String phone,
        String email = '',
        required String code,
        String? role,
        bool autoCreatePatient = false,
        bool forRegistration = false,
      }) async =>
          {
            'success': true,
            'token': 'jwt-sub-admin-token',
            'isSubAdmin': true,
            'user': {
              'id': 'sub-usr-1',
              'name': 'Hyderabad Coordinator',
              'email': 'sub@gshealth.in',
              'phone': phone,
              'role': 'Sub-Admin',
              'status': 'ACTIVE',
              'permissions': ['PATIENT_VIEW', 'REPORT_VIEW'],
              'assignedDistricts': [
                {'district_id': 'dist-hyd', 'district_name': 'Hyderabad'},
              ],
            },
          };

      String? navigatedRoute;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: AdminWebLoginScreen(
              resendCooldownDurationSeconds: 0,
              onAuthenticatedNavigate: (route) => navigatedRoute = route,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('admin_web_phone_input')), '9000000002');
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('admin_web_otp_input')), '445566');
      await tester.tap(find.byKey(const Key('admin_web_verify_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(navigatedRoute, '/sub-admin');
      expect(SessionService().currentSession?.role, 'Sub-Admin');
      expect(tester.takeException(), isNull);
    });

    testWidgets('6. Unauthorized Patient, Doctor, and Clinic OTP logins are strictly rejected', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      for (final blockedRole in const ['Patient', 'Doctor', 'Clinic']) {
        String? navigatedRoute;
        ApiService.debugRequestOtpOverride = ({required String phone, String email = ''}) async => {
              'success': true,
              'devOtp': '999888',
            };
        ApiService.debugVerifyOtpOverride = ({
          required String phone,
          String email = '',
          required String code,
          String? role,
          bool autoCreatePatient = false,
          bool forRegistration = false,
        }) async =>
            {
              'success': true,
              'token': 'jwt-non-admin-$blockedRole',
              'user': {
                'id': 'usr-$blockedRole',
                'name': 'Test $blockedRole',
                'phone': phone,
                'role': blockedRole,
                'status': 'ACTIVE',
              },
            };

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: AdminWebLoginScreen(
                key: ValueKey('login_$blockedRole'),
                resendCooldownDurationSeconds: 0,
                onAuthenticatedNavigate: (route) => navigatedRoute = route,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('admin_web_phone_input')), '9111100001');
        await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('admin_web_otp_input')), '999888');
        await tester.tap(find.byKey(const Key('admin_web_verify_otp_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(navigatedRoute, isNull, reason: '$blockedRole must never navigate into Admin Web');
        expect(SessionService().currentSession, isNull, reason: '$blockedRole session must remain cleared');
        expect(find.byKey(const Key('admin_web_login_error')), findsOneWidget);
        expect(find.textContaining('Access Denied'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('7. Login screen renders with ZERO RenderFlex overflow across 1366x620, 1366x768, 1440x900, 1920x1080, and 768x1024', (tester) async {
      for (final viewport in const [
        Size(1366, 620), // Browser viewport with address bar + bookmarks bar
        Size(1366, 768),
        Size(1440, 900),
        Size(1920, 1080),
        Size(768, 1024),
      ]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: AdminWebLoginScreen(
                key: ValueKey('vp_${viewport.width}x${viewport.height}'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Administrator Sign In'), findsOneWidget);
        expect(find.text('Email & Password'), findsNothing);
        expect(
          tester.takeException(),
          isNull,
          reason: 'Zero RenderFlex overflow required at ${viewport.width}x${viewport.height}',
        );
      }
    });
  });

  group('Admin Web Desktop & Tablet Responsive Shell', () {
    testWidgets('8. Renders without phone bezel across 1366px, 1440px, 1920px desktop and 768px tablet viewports with zero overflows', (tester) async {
      await SessionService().saveSession(
        token: 'jwt-admin-shell',
        role: 'ADMIN',
        userId: 'admin-1',
        name: 'GS Main Admin',
      );
      PatientProblemService().setAdminMode(true);

      for (final viewport in const [
        Size(1366, 768),
        Size(1440, 900),
        Size(1920, 1080),
        Size(768, 1024),
      ]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: AdminWebShellScreen(initialTab: 0),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(const Key('admin_web_desktop_shell')), findsOneWidget);
        expect(find.text('9:41'), findsNothing);
        expect(find.byType(AdminWebOverviewPanel), findsOneWidget);
        expect(find.byType(GsHealthAdminOverview), findsNothing);
        expect(find.byKey(const Key('admin_web_kpi_grid_primary')), findsOneWidget);

        // Verify KPI cards remain compact & proportioned (never stretched > 325px)
        final patientCardSize = tester.getSize(find.byKey(const Key('admin_web_stat_patients')));
        expect(
          patientCardSize.width,
          lessThanOrEqualTo(325.0),
          reason: 'KPI card width must stay compact at ${viewport.width}px',
        );
        expect(patientCardSize.height, lessThanOrEqualTo(105.0));

        if (viewport.width >= 1024) {
          expect(find.byKey(const Key('admin_desktop_profile_button')), findsOneWidget);
          expect(find.byKey(const Key('admin_desktop_refresh_button')), findsOneWidget);
          expect(find.text('Activity Calendar'), findsWidgets);
        } else {
          expect(find.byKey(const Key('admin_web_tablet_menu_btn')), findsOneWidget);
        }
        expect(tester.takeException(), isNull, reason: 'Zero layout overflow expected at ${viewport.width}x${viewport.height}');
      }
    });

    testWidgets('9. Mobile AdminDashboardScreen outside AdminWebPortalScope remains 100% untouched (uses GsHealthAdminOverview)', (tester) async {
      await SessionService().saveSession(
        token: 'jwt-mobile-admin',
        role: 'ADMIN',
        userId: 'admin-1',
        name: 'GS Main Admin',
      );
      PatientProblemService().setAdminMode(true);

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: AdminDashboardScreen(initialTab: 0),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(GsHealthAdminOverview), findsOneWidget);
      expect(find.byType(AdminWebOverviewPanel), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
