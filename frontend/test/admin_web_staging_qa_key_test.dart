import 'dart:convert';
import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin_web/admin_web_portal_scope.dart';
import 'package:dentaguru/features/admin_web/presentation/screens/admin_web_login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    SessionService().resetInMemoryCacheForTest();
    ApiService().clearAuthToken();
    ApiConstants.debugAllowOnScreenOtpOverride = true;
    ApiConstants.debugStagingOtpAccessKeyOverride = '';
  });

  tearDown(() async {
    ApiService.debugRequestOtpOverride = null;
    ApiService.debugRequestOtpWithContextOverride = null;
    ApiService.debugVerifyOtpOverride = null;
    ApiConstants.debugAllowOnScreenOtpOverride = null;
    ApiConstants.debugStagingOtpAccessKeyOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    ApiService().clearAuthToken();
  });

  group('GS Health Admin Web — Memory-Only Staging QA Access Key', () {
    testWidgets(
        '1. Masked QA key input sends runtime key via header, never persists to storage, and clears immediately on OTP verification',
        (tester) async {
      const runtimeQaKey = 'runtime_qa_secret_never_saved_2026';
      String? capturedKey;
      String? capturedPortal;
      String? navigatedRoute;

      ApiService.debugRequestOtpWithContextOverride = ({
        required String phone,
        String email = '',
        String? stagingOtpKeyOverride,
        String? clientPortal,
      }) async {
        capturedKey = stagingOtpKeyOverride;
        capturedPortal = clientPortal;
        return {
          'success': true,
          'message': 'Verification code ready on screen (testing mode).',
          'otp': '778899',
          'deliveryMode': 'on_screen',
          'isAdmin': true,
        };
      };

      ApiService.debugVerifyOtpOverride = ({
        required String phone,
        String email = '',
        required String code,
      }) async =>
          {
            'success': true,
            'isAdmin': true,
            'accessToken': 'fresh-admin-jwt-token',
            'refreshToken': 'fresh-admin-refresh-token',
            'user': {
              'id': 'admin-1',
              'name': 'Main Admin',
              'phone': '+919063663180',
              'role': 'ADMIN',
              'status': 'ACTIVE',
            },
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
              home: AdminWebLoginScreen(
                requireRuntimeStagingOtpKey: true,
                resendCooldownDurationSeconds: 5,
                onAuthenticatedNavigate: (route) => navigatedRoute = route,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify input is masked and disables browser autofill/suggestions
      final qaKeyFinder =
          find.byKey(const Key('admin_web_staging_qa_key_input'));
      expect(qaKeyFinder, findsOneWidget);
      final qaField = tester.widget<TextField>(qaKeyFinder);
      expect(qaField.obscureText, isTrue);
      expect(qaField.autocorrect, isFalse);
      expect(qaField.enableSuggestions, isFalse);
      expect(qaField.autofillHints, isNull);

      // Submitting without QA key is blocked cleanly
      await tester.enterText(
          find.byKey(const Key('admin_web_phone_input')), '9063663180');
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();
      expect(find.textContaining('Staging QA Access Key'), findsWidgets);
      expect(capturedKey, isNull);

      // Enter runtime QA key and request OTP
      await tester.enterText(qaKeyFinder, runtimeQaKey);
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(capturedKey, runtimeQaKey);
      expect(capturedPortal, 'admin_web');
      expect(find.text('Staging Test OTP: 778899'), findsOneWidget);

      // Verify OTP and sign in
      await tester.enterText(
          find.byKey(const Key('admin_web_otp_input')), '778899');
      await tester.tap(find.byKey(const Key('admin_web_verify_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(navigatedRoute, '/admin');

      // QA key MUST be cleared immediately from memory controller
      expect(qaField.controller?.text ?? '', isEmpty);

      // QA key MUST NOT exist anywhere in SharedPreferences or FlutterSecureStorage
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys()) {
        expect(prefs.get(k).toString(), isNot(contains(runtimeQaKey)));
      }
      const secureStorage = FlutterSecureStorage();
      final allSecure = await secureStorage.readAll();
      for (final entry in allSecure.entries) {
        expect(entry.value, isNot(contains(runtimeQaKey)));
      }
    });

    testWidgets(
        '2. Cancel action clears runtime QA key and OTP from memory immediately',
        (tester) async {
      const runtimeQaKey = 'runtime_qa_secret_cancel_check';

      ApiService.debugRequestOtpWithContextOverride = ({
        required String phone,
        String email = '',
        String? stagingOtpKeyOverride,
        String? clientPortal,
      }) async =>
          {
            'success': true,
            'otp': '112233',
            'deliveryMode': 'on_screen',
            'isAdmin': true,
          };

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: AdminWebPortalScope(
            child: MaterialApp(
              home: AdminWebLoginScreen(
                requireRuntimeStagingOtpKey: true,
                resendCooldownDurationSeconds: 5,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final qaKeyFinder =
          find.byKey(const Key('admin_web_staging_qa_key_input'));
      await tester.enterText(
          find.byKey(const Key('admin_web_phone_input')), '9063663180');
      await tester.enterText(qaKeyFinder, runtimeQaKey);
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('admin_web_cancel_otp_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('admin_web_cancel_otp_btn')));
      await tester.pumpAndSettle();

      final qaField = tester.widget<TextField>(qaKeyFinder);
      expect(qaField.controller?.text ?? '', isEmpty);
      expect(find.byKey(const Key('admin_web_otp_input')), findsNothing);
    });

    testWidgets(
        '3. Invalid QA key (403 STAGING_OTP_KEY_REQUIRED) and non-Admin role (403 ADMIN_WEB_ROLE_REQUIRED) are cleanly rejected',
        (tester) async {
      int callNum = 0;
      ApiService.debugRequestOtpWithContextOverride = ({
        required String phone,
        String email = '',
        String? stagingOtpKeyOverride,
        String? clientPortal,
      }) async {
        callNum++;
        if (callNum == 1) {
          return {
            'success': false,
            'status': 403,
            'code': 'STAGING_OTP_KEY_REQUIRED',
            'message':
                'Valid staging OTP access key is required for on-screen OTP testing.',
          };
        }
        return {
          'success': false,
          'status': 403,
          'code': 'ADMIN_WEB_ROLE_REQUIRED',
          'message':
              'Access Denied: Only authorized active GS Health Admin or Sub-Admin accounts can request an OTP on the Admin Web Portal.',
        };
      };

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: AdminWebPortalScope(
            child: MaterialApp(
              home: AdminWebLoginScreen(
                requireRuntimeStagingOtpKey: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(const Key('admin_web_phone_input')), '9063663180');
      await tester.enterText(
          find.byKey(const Key('admin_web_staging_qa_key_input')), 'wrong_key');
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pumpAndSettle();

      expect(
          find.textContaining('Valid staging OTP access key is required'),
          findsOneWidget);
      expect(find.byKey(const Key('admin_web_otp_input')), findsNothing);

      // Second attempt: unauthorized role (Patient)
      await tester.enterText(
          find.byKey(const Key('admin_web_phone_input')), '9000000004');
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pumpAndSettle();

      expect(
          find.textContaining('Only authorized active GS Health Admin'),
          findsOneWidget);
      expect(find.byKey(const Key('admin_web_otp_input')), findsNothing);
    });

    test(
        '4. ApiService.requestOtp preserves exact mobile behavior by default and sends header/portal only when explicitly supplied',
        () async {
      final capturedRequests = <http.Request>[];
      final mockClient = MockClient((req) async {
        capturedRequests.add(req);
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'OTP sent',
            'otp': '654321',
            'deliveryMode': 'on_screen',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      // A. Mobile call site (no optional overrides): uses ApiConstants.stagingOtpAccessKey, NO portal header/field
      ApiConstants.debugStagingOtpAccessKeyOverride = 'mobile_compile_key_test';
      final mobileRes = await ApiService().requestOtp(
        phone: '+919876543210',
        client: mockClient,
      );
      expect(mobileRes['success'], isTrue);
      expect(capturedRequests.length, 1);
      expect(capturedRequests[0].headers['x-staging-otp-key'],
          'mobile_compile_key_test');
      expect(capturedRequests[0].headers.containsKey('x-client-portal'),
          isFalse);
      final mobileBody =
          jsonDecode(capturedRequests[0].body) as Map<String, dynamic>;
      expect(mobileBody.containsKey('portal'), isFalse);

      // B. Admin Web call site (runtime key + clientPortal: admin_web)
      ApiConstants.debugStagingOtpAccessKeyOverride = '';
      final webRes = await ApiService().requestOtp(
        phone: '+919063663180',
        stagingOtpKeyOverride: 'runtime_web_only_key',
        clientPortal: 'admin_web',
        client: mockClient,
      );
      expect(webRes['success'], isTrue);
      expect(capturedRequests.length, 2);
      expect(capturedRequests[1].headers['x-staging-otp-key'],
          'runtime_web_only_key');
      expect(capturedRequests[1].headers['x-client-portal'], 'admin_web');
      final webBody =
          jsonDecode(capturedRequests[1].body) as Map<String, dynamic>;
      expect(webBody['portal'], 'admin_web');
    });

    testWidgets(
        '5. Default initial screen matches clean reference UI and reveals QA key field only on STAGING_OTP_KEY_REQUIRED',
        (tester) async {
      const runtimeQaKey = 'runtime_qa_on_demand_secret_2026';
      int requestCount = 0;
      String? secondAttemptKey;
      String? secondAttemptPortal;

      ApiService.debugRequestOtpWithContextOverride = ({
        required String phone,
        String email = '',
        String? stagingOtpKeyOverride,
        String? clientPortal,
      }) async {
        requestCount++;
        if (requestCount == 1) {
          return {
            'success': false,
            'status': 403,
            'code': 'STAGING_OTP_KEY_REQUIRED',
            'message':
                'Valid staging OTP access key is required for on-screen OTP testing.',
          };
        }
        secondAttemptKey = stagingOtpKeyOverride;
        secondAttemptPortal = clientPortal;
        return {
          'success': true,
          'message': 'Verification code ready on screen.',
          'otp': '445566',
          'deliveryMode': 'on_screen',
          'isAdmin': true,
        };
      };

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: AdminWebPortalScope(
            child: MaterialApp(
              home: AdminWebLoginScreen(
                resendCooldownDurationSeconds: 5,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Clean initial reference layout: mobile input, send button, GS Health Admin Web footer,
      // and NO upfront QA key field or error banner.
      expect(find.byKey(const Key('admin_web_phone_input')), findsOneWidget);
      expect(find.byKey(const Key('admin_web_send_otp_btn')), findsOneWidget);
      expect(find.text('GS Health Admin Web'), findsOneWidget);
      expect(find.text('Environment: Staging'), findsNothing);
      expect(find.byKey(const Key('admin_web_staging_qa_key_input')), findsNothing);
      expect(find.byKey(const Key('admin_web_login_error')), findsNothing);

      // Submit phone -> backend returns STAGING_OTP_KEY_REQUIRED -> reveals masked QA key field on demand
      await tester.enterText(
          find.byKey(const Key('admin_web_phone_input')), '9063663180');
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pumpAndSettle();

      final qaKeyFinder =
          find.byKey(const Key('admin_web_staging_qa_key_input'));
      expect(qaKeyFinder, findsOneWidget);
      expect(find.byKey(const Key('admin_web_login_error')), findsNothing);

      // Enter key in memory & send again -> succeeds with header & portal
      await tester.enterText(qaKeyFinder, runtimeQaKey);
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(secondAttemptKey, runtimeQaKey);
      expect(secondAttemptPortal, 'admin_web');
      expect(find.text('Staging Test OTP: 445566'), findsOneWidget);

      // Cancel clears QA key from memory AND hides the QA key field back to clean initial layout
      await tester.tap(find.byKey(const Key('admin_web_cancel_otp_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin_web_staging_qa_key_input')), findsNothing);
      expect(find.byKey(const Key('admin_web_otp_input')), findsNothing);
    });

    testWidgets(
        '6. Expired OTP cooldown error banner clears automatically and stale messages clear when phone changes',
        (tester) async {
      ApiService.debugRequestOtpWithContextOverride = ({
        required String phone,
        String email = '',
        String? stagingOtpKeyOverride,
        String? clientPortal,
      }) async =>
          {
            'success': false,
            'status': 429,
            'message': 'Please wait 2 seconds before requesting a new OTP.',
          };

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: AdminWebPortalScope(
            child: MaterialApp(
              home: AdminWebLoginScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(const Key('admin_web_phone_input')), '9281030535');
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();

      expect(find.byKey(const Key('admin_web_login_error')), findsOneWidget);
      expect(find.textContaining('Please wait 2 seconds'), findsOneWidget);

      // After 2 seconds elapse, expired cooldown error banner clears automatically
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.byKey(const Key('admin_web_login_error')), findsNothing);

      // Trigger error again, then edit phone number -> stale error clears immediately
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();
      expect(find.byKey(const Key('admin_web_login_error')), findsOneWidget);

      await tester.enterText(
          find.byKey(const Key('admin_web_phone_input')), '9063663180');
      await tester.pump();
      expect(find.byKey(const Key('admin_web_login_error')), findsNothing);

      // Drain remaining timer cleanly before widget disposal
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
