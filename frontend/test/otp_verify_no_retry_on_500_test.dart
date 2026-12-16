import 'dart:convert';
import 'dart:io';

import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiConstants.debugBaseUrlOverride = 'http://localhost:5000/api/v1';
    ApiService.debugVerifyOtpOverride = null;
  });

  tearDown(() {
    ApiConstants.debugBaseUrlOverride = null;
    ApiService.debugVerifyOtpOverride = null;
  });

  test('verifyOtp surfaces HTTP 500 directly and NEVER retries another candidate URL with the same OTP', () async {
    final hitUrls = <String>[];
    final client = MockClient((req) async {
      hitUrls.add(req.url.toString());
      return http.Response(
        jsonEncode({'success': false, 'message': 'Verification failed.'}),
        500,
      );
    });

    final res = await ApiService().verifyOtp(
      phone: '9281030535',
      code: '123456',
      role: 'Patient',
      autoCreatePatient: true,
      client: client,
    );

    expect(hitUrls.length, 1);
    expect(hitUrls.single, 'http://localhost:5000/api/v1/auth/otp/verify');
    expect(res['success'], isFalse);
    expect(res['status'], 500);
    expect(res['message'], 'Verification failed.');
  });

  test('verifyOtp retries candidate URL when first attempt fails with transport SocketException', () async {
    final hitUrls = <String>[];
    final client = MockClient((req) async {
      hitUrls.add(req.url.toString());
      if (hitUrls.length == 1) {
        throw const SocketException('Connection refused');
      }
      return http.Response(
        jsonEncode({
          'success': true,
          'accessToken': 'jwt-tok-1',
          'refreshToken': 'ref-tok-1',
          'user': {
            'id': 'pat-1',
            'name': 'Patient',
            'phone': '9281030535',
            'role': 'Patient',
          },
        }),
        200,
      );
    });

    final res = await ApiService().verifyOtp(
      phone: '9281030535',
      code: '123456',
      role: 'Patient',
      autoCreatePatient: true,
      client: client,
    );

    expect(hitUrls, [
      'http://localhost:5000/api/v1/auth/otp/verify',
      'http://127.0.0.1:5000/api/v1/auth/otp/verify',
    ]);
    expect(res['success'], isTrue);
    expect((res['user'] as Map)['phone'], '9281030535');
  });
}
