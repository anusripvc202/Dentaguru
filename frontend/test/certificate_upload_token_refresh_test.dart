import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

String _fakeJwt({required Duration expiresIn, String role = 'Doctor'}) {
  final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'}))).replaceAll('=', '');
  final expSec = DateTime.now().add(expiresIn).millisecondsSinceEpoch ~/ 1000;
  final payload = base64Url
      .encode(utf8.encode(jsonEncode({'id': 'doc-test-1', 'role': role, 'exp': expSec})))
      .replaceAll('=', '');
  return '$header.$payload.fakesig';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleBytes = Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34]);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugUploadCertificateOverride = null;
    ApiService.debugUploadCertificateHttpPostOverride = null;
    ApiService.debugRefreshAuthTokenOverride = null;
    await SessionService().clearSession(notifyBackend: false);
  });

  tearDown(() async {
    ApiService.debugUploadCertificateOverride = null;
    ApiService.debugUploadCertificateHttpPostOverride = null;
    ApiService.debugRefreshAuthTokenOverride = null;
    await SessionService().clearSession(notifyBackend: false);
  });

  test('1. HTTP 403 Invalid or expired token refreshes once and retries upload with new token', () async {
    final oldToken = _fakeJwt(expiresIn: const Duration(hours: 1));
    final freshToken = _fakeJwt(expiresIn: const Duration(hours: 2));
    await SessionService().saveSession(
      token: oldToken,
      refreshToken: 'valid-refresh-token',
      role: 'Doctor',
      userId: 'doc-test-1',
      name: 'Dr. Raghu',
    );

    int refreshCalls = 0;
    ApiService.debugRefreshAuthTokenOverride = (rt) async {
      refreshCalls++;
      expect(rt, equals('valid-refresh-token'));
      return {
        'success': true,
        'accessToken': freshToken,
        'refreshToken': 'rotated-refresh-token',
      };
    };

    final sentAuthHeaders = <String>[];
    ApiService.debugUploadCertificateHttpPostOverride = (uri, headers, body) async {
      sentAuthHeaders.add(headers['Authorization'] ?? '');
      if (sentAuthHeaders.length == 1) {
        return http.Response(
          jsonEncode({'success': false, 'message': 'Invalid or expired token.'}),
          403,
        );
      }
      return http.Response(
        jsonEncode({'success': true, 'verification': {'verificationStatus': 'PENDING_VERIFICATION'}}),
        200,
      );
    };

    final res = await ApiService().uploadVerificationCertificate(
      entityType: 'doctor',
      entityId: 'doc-test-1',
      bytes: sampleBytes,
      fileName: 'certificate.pdf',
      mimeType: 'application/pdf',
    );

    expect(res['success'], isTrue);
    expect(refreshCalls, equals(1));
    expect(sentAuthHeaders.length, equals(2));
    expect(sentAuthHeaders[0], equals('Bearer $oldToken'));
    expect(sentAuthHeaders[1], equals('Bearer $freshToken'));
  });

  test('2. Permanent refresh failure returns clear SESSION_EXPIRED message without looping', () async {
    final oldToken = _fakeJwt(expiresIn: const Duration(hours: 1));
    await SessionService().saveSession(
      token: oldToken,
      refreshToken: 'expired-refresh-token',
      role: 'Doctor',
      userId: 'doc-test-1',
      name: 'Dr. Raghu',
    );

    int refreshCalls = 0;
    ApiService.debugRefreshAuthTokenOverride = (rt) async {
      refreshCalls++;
      return {
        'success': false,
        'statusCode': 401,
        'code': 'REFRESH_TOKEN_EXPIRED',
        'message': 'Refresh token expired.',
      };
    };

    int postCalls = 0;
    ApiService.debugUploadCertificateHttpPostOverride = (uri, headers, body) async {
      postCalls++;
      return http.Response(
        jsonEncode({'success': false, 'message': 'Invalid or expired token.'}),
        403,
      );
    };

    final res = await ApiService().uploadVerificationCertificate(
      entityType: 'doctor',
      entityId: 'doc-test-1',
      bytes: sampleBytes,
      fileName: 'certificate.pdf',
      mimeType: 'application/pdf',
    );

    expect(res['success'], isFalse);
    expect(res['code'], equals('SESSION_EXPIRED'));
    expect(res['message'].toString().toLowerCase(), contains('session has expired'));
    expect(refreshCalls, equals(1));
    expect(postCalls, equals(1));
  });

  test('3. Account deactivation 403 is NOT retried and preserves server message', () async {
    final token = _fakeJwt(expiresIn: const Duration(hours: 1));
    await SessionService().saveSession(
      token: token,
      refreshToken: 'rt-1',
      role: 'Doctor',
      userId: 'doc-test-1',
    );

    int refreshCalls = 0;
    ApiService.debugRefreshAuthTokenOverride = (_) async {
      refreshCalls++;
      return {'success': true, 'accessToken': _fakeJwt(expiresIn: const Duration(hours: 2))};
    };

    int postCalls = 0;
    ApiService.debugUploadCertificateHttpPostOverride = (uri, headers, body) async {
      postCalls++;
      return http.Response(
        jsonEncode({
          'success': false,
          'code': 'ACCOUNT_DEACTIVATED',
          'message': 'Access Denied: Your account has been deactivated by the Main Admin.',
        }),
        403,
      );
    };

    final res = await ApiService().uploadVerificationCertificate(
      entityType: 'doctor',
      entityId: 'doc-test-1',
      bytes: sampleBytes,
      fileName: 'certificate.pdf',
      mimeType: 'application/pdf',
    );

    expect(res['success'], isFalse);
    expect(res['code'], equals('ACCOUNT_DEACTIVATED'));
    expect(refreshCalls, equals(0));
    expect(postCalls, equals(1));
  });

  test('4. HTTP 500 is NOT blindly retried (prevents duplicate storage uploads)', () async {
    final token = _fakeJwt(expiresIn: const Duration(hours: 1));
    await SessionService().saveSession(
      token: token,
      refreshToken: 'rt-1',
      role: 'Doctor',
      userId: 'doc-test-1',
    );

    int postCalls = 0;
    ApiService.debugUploadCertificateHttpPostOverride = (uri, headers, body) async {
      postCalls++;
      return http.Response(
        jsonEncode({'success': false, 'message': 'Storage temporarily unavailable'}),
        500,
      );
    };

    final res = await ApiService().uploadVerificationCertificate(
      entityType: 'doctor',
      entityId: 'doc-test-1',
      bytes: sampleBytes,
      fileName: 'certificate.pdf',
      mimeType: 'application/pdf',
    );

    expect(res['success'], isFalse);
    expect(postCalls, equals(1));
  });

  test('5. Upload timeout returns UPLOAD_TIMEOUT without blind duplicate retry', () async {
    final token = _fakeJwt(expiresIn: const Duration(hours: 1));
    await SessionService().saveSession(
      token: token,
      refreshToken: 'rt-1',
      role: 'Doctor',
      userId: 'doc-test-1',
    );

    int postCalls = 0;
    ApiService.debugUploadCertificateHttpPostOverride = (uri, headers, body) async {
      postCalls++;
      throw TimeoutException('Request timed out');
    };

    final res = await ApiService().uploadVerificationCertificate(
      entityType: 'doctor',
      entityId: 'doc-test-1',
      bytes: sampleBytes,
      fileName: 'certificate.pdf',
      mimeType: 'application/pdf',
    );

    expect(res['success'], isFalse);
    expect(res['code'], equals('UPLOAD_TIMEOUT'));
    expect(postCalls, equals(1));
  });

  test('6. Pre-flight refresh upgrades expiring access token BEFORE uploading', () async {
    final expiringToken = _fakeJwt(expiresIn: const Duration(seconds: 10));
    final freshToken = _fakeJwt(expiresIn: const Duration(hours: 2));
    await SessionService().saveSession(
      token: expiringToken,
      refreshToken: 'valid-rt',
      role: 'Doctor',
      userId: 'doc-test-1',
    );

    int refreshCalls = 0;
    ApiService.debugRefreshAuthTokenOverride = (_) async {
      refreshCalls++;
      return {
        'success': true,
        'accessToken': freshToken,
        'refreshToken': 'new-rt',
      };
    };

    final sentAuthHeaders = <String>[];
    ApiService.debugUploadCertificateHttpPostOverride = (uri, headers, body) async {
      sentAuthHeaders.add(headers['Authorization'] ?? '');
      return http.Response(jsonEncode({'success': true}), 200);
    };

    final res = await ApiService().uploadVerificationCertificate(
      entityType: 'clinic',
      entityId: 'cli-test-1',
      bytes: sampleBytes,
      fileName: 'dmho.pdf',
      mimeType: 'application/pdf',
    );

    expect(res['success'], isTrue);
    expect(refreshCalls, equals(1));
    expect(sentAuthHeaders.length, equals(1));
    expect(sentAuthHeaders.first, equals('Bearer $freshToken'));
  });
}
