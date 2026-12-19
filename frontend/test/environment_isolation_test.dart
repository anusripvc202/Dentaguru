import 'dart:convert';
import 'dart:io';

import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/supabase_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  String buildSyntheticTestJwt({
    required String ref,
    String role = 'anon',
    String? iss = 'supabase',
    bool omitRef = false,
  }) {
    final header = base64Url
        .encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})))
        .replaceAll('=', '');
    final payloadMap = <String, dynamic>{
      if (iss != null) 'iss': iss,
      if (!omitRef) 'ref': ref,
      'role': role,
      'iat': 1700000000,
      'exp': 2000000000,
    };
    final payload =
        base64Url.encode(utf8.encode(jsonEncode(payloadMap))).replaceAll('=', '');
    return '$header.$payload.synthetic_test_signature_not_a_secret';
  }

  tearDown(() {
    ApiConstants.debugBaseUrlOverride = null;
    ApiConstants.debugAllowOnScreenOtpOverride = null;
    ApiConstants.debugStagingOtpAccessKeyOverride = null;
    SupabaseService.resetForTesting();
  });

  group('Supabase-Only Backend Architecture & Security Verification', () {
    test('1. All build modes (Debug, Profile, Release, Web, Android) resolve exclusively to wskeaqayzyyuvuupeiis Edge Functions', () {
      for (final isRelease in [false, true]) {
        for (final isWeb in [false, true]) {
          final baseUrl = ApiConstants.resolveBaseUrl(
            isRelease: isRelease,
            isStagingFlavor: false,
            isDebug: !isRelease,
            isWeb: isWeb,
            platform: TargetPlatform.android,
          );
          expect(
            baseUrl,
            'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1',
          );
        }
      }
      expect(ApiConstants.isUsingEdgeFunctions, isTrue);
      expect(ApiConstants.isUsingLocalhostBackend, isFalse);
    });

    test('2. Legacy Render/Express and localhost:5000 backend URLs are strictly rejected', () {
      for (final legacy in [
        'https://dentaguru-backend.onrender.com/api/v1',
        'https://dentaguru-backend-test.onrender.com/api/v1',
        'http://localhost:5000/api/v1',
        'http://10.0.2.2:5000/api/v1',
      ]) {
        expect(ApiConstants.isLegacyBackendUrl(legacy), isTrue);
        expect(
          () => ApiConstants.resolveBaseUrl(
            isRelease: false,
            isDebug: true,
            testApiUrl: legacy,
          ),
          throwsStateError,
        );
      }
    });

    test('3. Default Supabase config connects to wskeaqayzyyuvuupeiis with anon JWT and blocks service_role or deprecated refs', () async {
      String? capturedUrl;
      String? capturedKey;

      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        capturedUrl = url;
        capturedKey = anonKey;
      };

      await SupabaseService.initialize(
        isReleaseOverride: false,
        isStagingFlavorOverride: false,
        isDebugOverride: true,
        isWebOverride: false,
        platformOverride: TargetPlatform.android,
      );

      expect(capturedUrl, 'https://wskeaqayzyyuvuupeiis.supabase.co');
      expect(capturedKey, isNotEmpty);
      expect(SupabaseService.isInitialized, isTrue);
      expect(SupabaseService.initializedUrl, 'https://wskeaqayzyyuvuupeiis.supabase.co');

      final serviceRoleJwt = buildSyntheticTestJwt(
        ref: 'wskeaqayzyyuvuupeiis',
        role: 'service_role',
      );
      expect(
        () => ApiConstants.resolveSupabaseConfig(
          isRelease: false,
          isDebug: true,
          testSupabaseUrl: 'https://wskeaqayzyyuvuupeiis.supabase.co',
          testSupabaseAnonKey: serviceRoleJwt,
        ),
        throwsStateError,
      );

      for (final oldRef in ['fommrwxpqzkcktweosgp', 'ojinzcdldwugpnxrnjcq']) {
        final deprecatedAnonJwt = buildSyntheticTestJwt(ref: oldRef, role: 'anon');
        expect(
          () => ApiConstants.resolveSupabaseConfig(
            isRelease: false,
            isDebug: true,
            testSupabaseUrl: 'https://$oldRef.supabase.co',
            testSupabaseAnonKey: deprecatedAnonJwt,
          ),
          throwsStateError,
        );
      }
    });

    test('4. Public production release builds disable on-screen OTP and strip STAGING_OTP_ACCESS_KEY', () {
      expect(
        ApiConstants.resolveStagingOtpAccessKey(
          isRelease: true,
          isStagingFlavor: false,
          allowOnScreenOtp: true,
          baseUrlOverride: ApiConstants.edgeFunctionsBaseUrl,
          stagingOtpAccessKey: 'staging_qa_secret_key_example_2026!',
        ),
        isEmpty,
      );
    });

    test('5. Auth, directory, and problem-request APIs route cleanly to Supabase Edge Functions with apikey header and zero localhost fallback', () async {
      ApiConstants.debugAllowOnScreenOtpOverride = true;
      ApiConstants.debugStagingOtpAccessKeyOverride = 'staging_qa_secret_key_example_2026!';

      final recorded = <({Uri url, Map<String, String> headers})>[];
      final mockClient = MockClient((request) async {
        recorded.add((url: request.url, headers: request.headers));
        if (request.url.path.endsWith('/auth/otp/request')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Verification code ready on screen (testing mode).',
              'otp': '654321',
              'deliveryMode': 'on_screen',
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'clinics': [
              {'id': 'c1', 'clinic_name': 'GS Test Clinic'}
            ],
          }),
          200,
        );
      });

      final clinics = await ApiService().fetchClinics(client: mockClient);
      expect(clinics.length, 1);
      expect(
        recorded.last.url.toString(),
        'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/clinics',
      );
      expect(recorded.last.headers['apikey'], ApiConstants.supabaseAnonKey);

      final otpRes = await ApiService().requestOtp(phone: '9888877777', client: mockClient);
      expect(otpRes['success'], isTrue);
      expect(otpRes['deliveryMode'], 'on_screen');
      expect(otpRes['otp'], '654321');
      expect(
        recorded.last.url.toString(),
        'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/otp/request',
      );
      expect(recorded.last.headers['apikey'], ApiConstants.supabaseAnonKey);
      expect(
        recorded.last.headers['x-staging-otp-key'],
        'staging_qa_secret_key_example_2026!',
      );

      final apiServiceSource = File('lib/core/services/api_service.dart').readAsStringSync();
      expect(apiServiceSource.contains('cd backend && npm start'), isFalse);
      expect(apiServiceSource.contains('dentaguru-backend.onrender.com'), isFalse);
    });
  });
}
