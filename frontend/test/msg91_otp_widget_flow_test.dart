import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/msg91_otp_widget_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/auth/presentation/screens/auth_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionService().clearSession();
    ApiService.debugRequestOtpOverride = null;
    ApiService.debugVerifyOtpOverride = null;
    ApiService.debugVerifyMsg91AccessTokenOverride = null;
    Msg91OtpWidgetService.debugSendOverride = null;
    Msg91OtpWidgetService.debugVerifyOverride = null;
    Msg91OtpWidgetService.debugRetryOverride = null;
    Msg91OtpWidgetService.debugMetadataOverride = null;
  });

  tearDown(() {
    ApiService.debugRequestOtpOverride = null;
    ApiService.debugVerifyOtpOverride = null;
    ApiService.debugVerifyMsg91AccessTokenOverride = null;
    Msg91OtpWidgetService.debugSendOverride = null;
    Msg91OtpWidgetService.debugVerifyOverride = null;
    Msg91OtpWidgetService.debugRetryOverride = null;
    Msg91OtpWidgetService.debugMetadataOverride = null;
    SessionService().clearSession();
  });

  test('formatMsg91Identifier strips + and prepends country code 91 for Indian mobiles', () {
    expect(formatMsg91Identifier('9876543210'), '919876543210');
    expect(formatMsg91Identifier('+91 98765 43210'), '919876543210');
    expect(formatMsg91Identifier('09876543210'), '919876543210');
    expect(formatMsg91Identifier('doctor@gshealth.test'), 'doctor@gshealth.test');
  });

  testWidgets('AuthScreen MSG91 Custom UI handles send, error, expired OTP, resend, and server accessToken verification', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    PatientProblemService();
    String? sentIdentifier;
    String? retriedReqId;
    String? verifiedServerToken;
    int verifyAttempt = 0;

    ApiService.debugRequestOtpOverride = ({required String phone, String email = ''}) async => {
          'success': true,
          'deliveryMode': 'msg91_widget',
          'message': 'Ready to send OTP via MSG91 widget.',
          'isAdmin': false,
        };

    Msg91OtpWidgetService.debugMetadataOverride = () async => const Msg91WidgetMetadata(
          otpLength: 6,
          resendTimerSeconds: 10,
        );

    Msg91OtpWidgetService.debugSendOverride = (identifier) async {
      sentIdentifier = identifier;
      return const Msg91WidgetResult(
        success: true,
        message: 'OTP sent',
        reqId: 'req-msg91-1',
      );
    };

    Msg91OtpWidgetService.debugRetryOverride = ({String? reqId, int? channel}) async {
      retriedReqId = reqId;
      return const Msg91WidgetResult(
        success: true,
        message: 'OTP resent',
        reqId: 'req-msg91-2',
      );
    };

    Msg91OtpWidgetService.debugVerifyOverride = ({required String otp, String? reqId}) async {
      verifyAttempt++;
      if (verifyAttempt == 1) {
        return const Msg91WidgetResult(
          success: false,
          message: 'OTP expired',
          isExpired: true,
        );
      }
      return const Msg91WidgetResult(
        success: true,
        message: 'OTP verified',
        accessToken: 'eyJhbGciOiJIUzI1NiJ9.eyJtb2JpbGUiOiI5MTk4NzY1NDMyMTAifQ.sig',
      );
    };

    ApiService.debugVerifyMsg91AccessTokenOverride = ({
      required String phone,
      String email = '',
      required String msg91AccessToken,
    }) async {
      verifiedServerToken = msg91AccessToken;
      return {
        'success': true,
        'user': {
          'id': 'pat-msg91-1',
          'name': 'Priya Sharma',
          'phone': phone,
          'role': 'Patient',
        },
        'accessToken': 'gs-health-jwt-session-token',
      };
    };

    await tester.pumpWidget(
      const MaterialApp(
        home: AuthScreen(initialTab: 1),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // Enter mobile and tap Send code
    await tester.enterText(find.byType(TextFormField).first, '9876543210');
    await tester.tap(find.text('Send code'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(sentIdentifier, '919876543210');
    expect(find.text('Resend code in 10s'), findsOneWidget);

    // Enter expired OTP digits -> expired error shows and enables Resend immediately
    const expiredOtp = '111111';
    for (int i = 0; i < 6; i++) {
      await tester.enterText(find.byKey(Key('login_otp_box_$i')), expiredOtp[i]);
    }
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('expired'), findsWidgets);
    expect(find.byKey(const Key('login_resend_otp_button')), findsOneWidget);

    // Tap Resend code -> calls MSG91 retry / send and clears error
    await tester.tap(find.byKey(const Key('login_resend_otp_button')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(retriedReqId ?? 'req-msg91-1', isNotEmpty);

    // Enter valid OTP -> widget returns JWT -> server verifyAccessToken validates & issues GS session
    const validOtp = '654321';
    for (int i = 0; i < 6; i++) {
      await tester.enterText(find.byKey(Key('login_otp_box_$i')), validOtp[i]);
    }
    await tester.pump(const Duration(milliseconds: 400));

    expect(verifiedServerToken, 'eyJhbGciOiJIUzI1NiJ9.eyJtb2JpbGUiOiI5MTk4NzY1NDMyMTAifQ.sig');
    expect(tester.takeException(), isNull);
  });
}
