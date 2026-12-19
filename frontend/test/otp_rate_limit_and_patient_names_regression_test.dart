import 'dart:convert';

import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/auth/presentation/screens/auth_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiConstants.debugBaseUrlOverride = null;
    ApiConstants.debugAllowOnScreenOtpOverride = null;
    ApiConstants.debugStagingOtpAccessKeyOverride = null;
    ApiService.debugRequestOtpOverride = null;
    ApiService.debugRequestOtpWithContextOverride = null;
    ApiService.debugVerifyOtpOverride = null;
    await PatientProblemService().clearAllData();
  });

  test('ApiService.requestOtp never retries 429 or 502 and forwards remainingSeconds/reason', () async {
    int attempts = 0;
    final rateLimitedClient = MockClient((req) async {
      attempts++;
      return http.Response(
        jsonEncode({
          'success': false,
          'reason': 'RATE_LIMIT',
          'code': 'OTP_RATE_LIMIT',
          'remainingSeconds': 890,
          'retryAfterSeconds': 890,
          'message': 'Too many OTP requests. Please wait 15 minutes before requesting again.',
        }),
        429,
      );
    });

    final res = await ApiService().requestOtp(phone: '9063663180', client: rateLimitedClient);
    expect(attempts, 1);
    expect(res['success'], isFalse);
    expect(res['status'], 429);
    expect(res['reason'], 'RATE_LIMIT');
    expect(res['remainingSeconds'], 890);
    expect(res['retryAfterSeconds'], 890);

    int attempts502 = 0;
    final gatewayClient = MockClient((req) async {
      attempts502++;
      return http.Response('Bad Gateway', 502);
    });
    final res502 = await ApiService().requestOtp(phone: '9063663180', client: gatewayClient);
    expect(attempts502, 1);
    expect(res502['success'], isFalse);
  });

  test('PatientConsultationRequest.fromJson and PatientReferral.fromJson resolve real non-placeholder names', () {
    final req = PatientConsultationRequest.fromJson({
      'id': 'req-1',
      'patient_id': 'pat-1',
      'patientName': 'Patient',
      'patient': {'id': 'pat-1', 'name': 'Lakshmi Devi', 'phone': '9000012345'},
      'problemCategory': 'Dental Pain',
      'status': 'Submitted',
    });
    expect(req.patientName, 'Lakshmi Devi');

    final ref = PatientReferral.fromJson({
      'id': 'ref-1',
      'referred_patient_id': 'pat-2',
      'referredPatientName': '',
      'referred_patient': {'id': 'pat-2', 'name': 'Venkat Rao'},
    });
    expect(ref.referredPatientName, 'Venkat Rao');
  });

  test('PatientProblemService.syncAppointmentsFromApi never leaks currentPatient.name and upgrades placeholder names', () async {
    final service = PatientProblemService();
    await SessionService().saveSession(
      token: 'tok-test-1',
      userId: 'pat-real-1',
      role: 'Patient',
      phone: '9999988888',
      name: 'Leaky User Name',
    );
    service.currentPatient = PatientProfile(
      id: 'pat-real-1',
      name: 'Leaky User Name',
      phone: '9999988888',
    );
    service.addTestPatient(PatientProfile(id: 'pat-real-1', name: 'Patient'));

    int callCount = 0;
    final mockClient = MockClient((req) async {
      if (req.url.path.contains('/appointments')) {
        callCount++;
        final returnedName = callCount == 1 ? 'Patient' : 'Ramesh Nair';
        return http.Response(
          jsonEncode({
            'success': true,
            'appointments': [
              {
                'id': 'appt-1',
                'patient_id': 'pat-real-1',
                'patient_name': returnedName,
                'dentist_id': 'doc-1',
                'date': '2026-12-20',
                'time_slot': '10:00 AM',
                'status': 'CONFIRMED',
              },
            ],
            'pagination': {'page': 1, 'limit': 50, 'total': 1, 'totalPages': 1, 'hasMore': false},
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    await http.runWithClient(() => service.syncAppointmentsFromApi(), () => mockClient);
    final reqAfterFirst = service.requests.where((r) => r.id == 'appt-1').firstOrNull;
    expect(reqAfterFirst, isNotNull);
    expect(reqAfterFirst!.patientName, isNot('Leaky User Name'));
    expect(reqAfterFirst.patientName, 'Patient Consultation');

    await http.runWithClient(() => service.syncAppointmentsFromApi(), () => mockClient);
    final syncedPat = service.allPatients.where((p) => p.id == 'pat-real-1').firstOrNull;
    expect(syncedPat, isNotNull);
    expect(syncedPat!.name, 'Ramesh Nair');
  });

  testWidgets('AuthScreen Stage-1 displays 429 rate-limit banner + countdown and disables rapid retry', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.resetPhysicalSize);

    int otpCalls = 0;
    ApiService.debugRequestOtpOverride = ({required String phone, String email = ''}) async {
      otpCalls++;
      return {
        'success': false,
        'status': 429,
        'reason': 'RATE_LIMIT',
        'code': 'OTP_RATE_LIMIT',
        'remainingSeconds': 120,
        'retryAfterSeconds': 120,
        'message': 'Too many OTP requests. Please wait 15 minutes before requesting again.',
      };
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AuthScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final phoneField = find.byType(TextFormField).first;
    await tester.enterText(phoneField, '9063663180');
    await tester.pump();

    final sendButton = find.byKey(const Key('login_send_code_button'));
    expect(sendButton, findsOneWidget);
    await tester.tap(sendButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(otpCalls, 1);
    expect(find.byKey(const Key('login_stage1_otp_error_banner')), findsOneWidget);
    expect(find.textContaining('Wait '), findsOneWidget);

    // Tapping again while in cooldown should NOT trigger another API call
    await tester.tap(sendButton, warnIfMissed: false);
    await tester.pump();
    expect(otpCalls, 1);
  });
}
