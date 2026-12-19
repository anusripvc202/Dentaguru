import 'dart:convert';

import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/services/supabase_service.dart';
import 'package:dentaguru/features/admin_web/presentation/screens/admin_web_login_screen.dart';
import 'package:dentaguru/features/auth/presentation/screens/auth_screen.dart';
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
    ApiConstants.debugBaseUrlOverride = null;
    ApiConstants.debugAllowOnScreenOtpOverride = null;
    ApiConstants.debugStagingOtpAccessKeyOverride = null;
    ApiService.debugRequestOtpOverride = null;
    ApiService.debugRequestOtpWithContextOverride = null;
    ApiService.debugVerifyOtpOverride = null;
    SupabaseService.activeOnScreenTestingMode = false;
    SupabaseService.debugSendEmailOtpOverride = null;
  });

  tearDown(() {
    ApiConstants.debugBaseUrlOverride = null;
    ApiConstants.debugAllowOnScreenOtpOverride = null;
    ApiConstants.debugStagingOtpAccessKeyOverride = null;
    ApiService.debugRequestOtpOverride = null;
    ApiService.debugRequestOtpWithContextOverride = null;
    ApiService.debugVerifyOtpOverride = null;
    SupabaseService.activeOnScreenTestingMode = false;
    SupabaseService.debugSendEmailOtpOverride = null;
  });

  group('GS HEALTH Edge Functions On-Screen OTP Flow (Staging vs Production)', () {
    test('1. Authorized Staging OTP requests return on-screen OTP for Patient, Doctor, and Clinic; unauthorized (missing/wrong key) returns 403', () async {
      ApiConstants.debugAllowOnScreenOtpOverride = true;

      for (final role in ['Patient', 'Doctor', 'Clinic']) {
        final phone = role == 'Patient'
            ? '9000011111'
            : (role == 'Doctor' ? '9000022222' : '9000033333');

        // Unauthorized request (no staging key compiled in) -> HTTP 403 STAGING_OTP_KEY_REQUIRED
        ApiConstants.debugStagingOtpAccessKeyOverride = '';
        final unauthClient = MockClient((req) async {
          expect(
            req.url.toString(),
            'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request',
          );
          expect(req.headers.containsKey('x-staging-otp-key'), isFalse);
          expect(req.headers['apikey'], ApiConstants.supabaseAnonKey);
          return http.Response(
            jsonEncode({
              'success': false,
              'code': 'STAGING_OTP_KEY_REQUIRED',
              'message': 'Valid staging OTP access key is required for on-screen OTP testing.',
            }),
            403,
          );
        });

        final unauthRes = await ApiService().requestOtp(phone: phone, client: unauthClient);
        expect(unauthRes['success'], isFalse);
        expect(unauthRes['status'], 403);
        expect(unauthRes['code'], 'STAGING_OTP_KEY_REQUIRED');

        // Authorized request (matching x-staging-otp-key) -> HTTP 200 on_screen OTP
        ApiConstants.debugStagingOtpAccessKeyOverride = 'staging_test_access_key_32chars_ok';
        final authClient = MockClient((req) async {
          expect(
            req.url.toString(),
            'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request',
          );
          expect(req.headers['x-staging-otp-key'], 'staging_test_access_key_32chars_ok');
          expect(req.headers['apikey'], ApiConstants.supabaseAnonKey);
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['phone'], phone);
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Verification code ready on screen (testing mode).',
              'otp': '482910',
              'deliveryMode': 'on_screen',
              'isAdmin': false,
            }),
            200,
          );
        });

        final authRes = await ApiService().requestOtp(phone: phone, client: authClient);
        expect(authRes['success'], isTrue);
        expect(authRes['deliveryMode'], 'on_screen');
        expect(authRes['otp'], '482910');

        // Verify valid OTP preserves role & session token
        final verifyClient = MockClient((req) async {
          expect(
            req.url.toString(),
            'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/verify',
          );
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['phone'], phone);
          expect(body['code'], '482910');
          expect(body['role'], role);
          return http.Response(
            jsonEncode({
              'success': true,
              'accessToken': 'jwt_$role',
              'refreshToken': 'ref_$role',
              'user': {
                'id': 'id_$role',
                'name': 'Test $role',
                'phone': '+91$phone',
                'role': role,
              },
            }),
            200,
          );
        });

        final verifyRes = await ApiService().verifyOtp(
          phone: phone,
          code: '482910',
          role: role,
          client: verifyClient,
        );
        expect(verifyRes['success'], isTrue);
        expect((verifyRes['user'] as Map)['role'], role);
      }
    });

    test('2. OTP verification handles invalid OTP attempts and expired OTP rejections cleanly', () async {
      final invalidClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'success': false,
            'message': 'Invalid OTP code. 4 attempt(s) remaining.',
          }),
          400,
        );
      });
      final invalidRes = await ApiService().verifyOtp(
        phone: '9000011111',
        code: '000000',
        role: 'Patient',
        client: invalidClient,
      );
      expect(invalidRes['success'], isFalse);
      expect(invalidRes['status'], 400);
      expect(invalidRes['message'], contains('Invalid OTP code'));

      final expiredClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'success': false,
            'message': 'OTP expired. Please request a new verification code.',
          }),
          400,
        );
      });
      final expiredRes = await ApiService().verifyOtp(
        phone: '9000011111',
        code: '482910',
        role: 'Patient',
        client: expiredClient,
      );
      expect(expiredRes['success'], isFalse);
      expect(expiredRes['status'], 400);
      expect(expiredRes['message'], contains('OTP expired'));
    });

    test('3. Production release builds NEVER expose OTP on-screen or emit x-staging-otp-key', () async {
      ApiConstants.debugAllowOnScreenOtpOverride = false;
      expect(
        ApiConstants.resolveStagingOtpAccessKey(
          isRelease: true,
          isStagingFlavor: false,
          allowOnScreenOtp: true,
          baseUrlOverride: ApiConstants.edgeFunctionsBaseUrl,
          stagingOtpAccessKey: 'staging_test_access_key_32chars_ok',
        ),
        isEmpty,
      );

      final prodClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'OTP sent successfully to your mobile number.',
            'otp': '999999',
            'deliveryMode': 'on_screen',
          }),
          200,
        );
      });
      final prodRes = await ApiService().requestOtp(
        phone: '9000011111',
        client: prodClient,
      );
      expect(prodRes['success'], isTrue);
      expect(prodRes.containsKey('otp'), isFalse);
      expect(prodRes['deliveryMode'], isNull);
    });

    testWidgets('4. AuthScreen displays on-screen OTP banner for Patient, Doctor, and Clinic in Staging mode', (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      ApiConstants.debugAllowOnScreenOtpOverride = true;
      ApiService.debugRequestOtpOverride = ({required String phone, String email = ''}) async => {
        'success': true,
        'message': 'Verification code ready on screen (testing mode).',
        'otp': '739201',
        'deliveryMode': 'on_screen',
        'isAdmin': false,
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: AuthScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Doctor'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '9063663180');
      await tester.ensureVisible(find.text('Send code'));
      await tester.tap(find.text('Send code'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('login_onscreen_otp_banner')), findsOneWidget);
      expect(find.text('Your verification code: 739201'), findsOneWidget);
    });

    test('5. ApiConstants.shouldDisplayOnScreenOtp & real delivery mode disable on-screen OTP automatically', () async {
      ApiConstants.debugAllowOnScreenOtpOverride = true;
      expect(
        ApiConstants.shouldDisplayOnScreenOtp({'deliveryMode': 'on_screen', 'otp': '123456'}),
        isTrue,
      );
      expect(
        ApiConstants.shouldDisplayOnScreenOtp({'deliveryMode': 'msg91_widget', 'otp': '123456'}),
        isFalse,
      );
      expect(
        ApiConstants.shouldDisplayOnScreenOtp({'deliveryMode': 'sms'}),
        isFalse,
      );

      final realDeliveryClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'deliveryMode': 'msg91_widget',
            'message': 'Ready to send OTP via MSG91 widget.',
          }),
          200,
        );
      });
      final res = await ApiService().requestOtp(phone: '9000011111', client: realDeliveryClient);
      expect(res['success'], isTrue);
      expect(res['deliveryMode'], 'msg91_widget');
      expect(res.containsKey('otp'), isFalse);
      expect(SupabaseService.activeOnScreenTestingMode, isFalse);

      ApiConstants.debugAllowOnScreenOtpOverride = false;
      expect(
        ApiConstants.shouldDisplayOnScreenOtp({'deliveryMode': 'on_screen', 'otp': '123456'}),
        isFalse,
      );
    });

    test('6. SupabaseService.sendEmailOtp suppresses real email OTP during on_screen testing and dispatches in real mode', () async {
      int realEmailDispatchCount = 0;
      SupabaseService.debugSendEmailOtpOverride = (email) async {
        realEmailDispatchCount += 1;
        return {'success': true, 'message': 'Dispatched to $email'};
      };

      ApiConstants.debugAllowOnScreenOtpOverride = true;
      SupabaseService.activeOnScreenTestingMode = true;

      final suppressed = await SupabaseService().sendEmailOtp('qa-patient@example.com');
      expect(suppressed['success'], isTrue);
      expect(suppressed['blockedRealEmail'], isTrue);
      expect(suppressed['deliveryMode'], 'on_screen');
      expect(realEmailDispatchCount, 0);

      // Switching back to real delivery immediately re-enables email OTP dispatch
      SupabaseService.activeOnScreenTestingMode = false;
      final realRes = await SupabaseService().sendEmailOtp('qa-patient@example.com');
      expect(realRes['success'], isTrue);
      expect(realEmailDispatchCount, 1);
    });

    testWidgets('7. AuthScreen hides on-screen banner when real delivery mode (msg91_widget) is returned', (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      ApiConstants.debugAllowOnScreenOtpOverride = true;
      ApiService.debugRequestOtpOverride = ({required String phone, String email = ''}) async => {
        'success': true,
        'otp': '999999', // even if stray otp field were present, non-on_screen deliveryMode must hide banner
        'deliveryMode': 'sms',
        'message': 'OTP sent successfully.',
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: AuthScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, '9000011111');
      await tester.ensureVisible(find.text('Send code'));
      await tester.tap(find.text('Send code'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('login_onscreen_otp_banner')), findsNothing);
    });

    testWidgets('8. AdminWebLoginScreen renders on-screen OTP only when allowOnScreenOtpDisplay && deliveryMode == on_screen', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      ApiConstants.debugAllowOnScreenOtpOverride = true;
      String activeMode = 'on_screen';
      ApiService.debugRequestOtpWithContextOverride = ({
        required String phone,
        String email = '',
        String? stagingOtpKeyOverride,
        String? clientPortal,
      }) async => {
        'success': true,
        'otp': '552211',
        'deliveryMode': activeMode,
        'isAdmin': true,
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: AdminWebLoginScreen(resendCooldownDurationSeconds: 0),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('admin_web_phone_input')), '9000033333');
      await tester.tap(find.byKey(const Key('admin_web_send_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('admin_web_staging_otp_banner')), findsOneWidget);
      expect(find.text('Staging Test OTP: 552211'), findsOneWidget);

      // Simulate backend switching to real SMS delivery
      activeMode = 'sms';
      await tester.ensureVisible(find.byKey(const Key('admin_web_resend_otp_btn')));
      await tester.tap(find.byKey(const Key('admin_web_resend_otp_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('admin_web_staging_otp_banner')), findsNothing);
    });
  });
}
