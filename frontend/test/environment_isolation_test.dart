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
    final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'}))).replaceAll('=', '');
    final payloadMap = <String, dynamic>{
      if (iss != null) 'iss': iss,
      if (!omitRef) 'ref': ref,
      'role': role,
      'iat': 1700000000,
      'exp': 2000000000,
    };
    final payload = base64Url.encode(utf8.encode(jsonEncode(payloadMap))).replaceAll('=', '');
    return '$header.$payload.synthetic_test_signature_not_a_secret';
  }

  tearDown(() {
    ApiConstants.debugBaseUrlOverride = null;
    ApiConstants.debugAllowOnScreenOtpOverride = null;
    ApiConstants.debugStagingOtpAccessKeyOverride = null;
    SupabaseService.resetForTesting();
  });

  group('Flutter Debug & Release Environment Isolation', () {
    test('1. Debug mode using local test backend rejects production Supabase project ref', () async {
      bool initializerCalled = false;
      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        initializerCalled = true;
      };

      await expectLater(
        () => SupabaseService.initialize(
          isReleaseOverride: false,
          isDebugOverride: true,
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          testSupabaseUrlOverride: 'https://fommrwxpqzkcktweosgp.supabase.co',
          testSupabaseAnonKeyOverride: 'test_dummy_anon_key_non_secret',
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('Debug Isolation Error'),
              contains('fommrwxpqzkcktweosgp'),
              isNot(contains('test_dummy_anon_key_non_secret')),
            ),
          ),
        ),
      );

      expect(initializerCalled, isFalse);
      expect(SupabaseService.isInitialized, isFalse);
      expect(SupabaseService.initializedUrl, isNull);
    });

    test('2. Missing TEST_SUPABASE_URL / TEST_SUPABASE_ANON_KEY fails closed in debug mode', () async {
      bool initializerCalled = false;
      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        initializerCalled = true;
      };

      // Android debug with missing credentials
      await expectLater(
        () => SupabaseService.initialize(
          isReleaseOverride: false,
          isDebugOverride: true,
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          testSupabaseUrlOverride: '',
          testSupabaseAnonKeyOverride: '',
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('TEST_SUPABASE_URL'),
              contains('TEST_SUPABASE_ANON_KEY'),
              contains('Refusing to fall back to production Supabase'),
            ),
          ),
        ),
      );

      // URL provided but anon key missing
      await expectLater(
        () => SupabaseService.initialize(
          isReleaseOverride: false,
          isDebugOverride: true,
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          testSupabaseUrlOverride: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
          testSupabaseAnonKeyOverride: '',
        ),
        throwsA(isA<StateError>()),
      );

      expect(initializerCalled, isFalse);
      expect(SupabaseService.isInitialized, isFalse);
      expect(SupabaseService.lastInitError, isNotNull);
    });

    test('3. Valid test credentials initialize dedicated gs-health-test Supabase project', () async {
      String? capturedUrl;
      String? capturedKey;
      bool? capturedDebug;

      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        capturedUrl = url;
        capturedKey = anonKey;
        capturedDebug = debug;
      };

      await SupabaseService.initialize(
        isReleaseOverride: false,
        isDebugOverride: true,
        isWebOverride: false,
        platformOverride: TargetPlatform.android,
        testSupabaseUrlOverride: 'https://ojinzcdldwugpnxrnjcq.supabase.co/',
        testSupabaseAnonKeyOverride: 'gs_health_test_anon_key_fixture',
      );

      expect(capturedUrl, 'https://ojinzcdldwugpnxrnjcq.supabase.co');
      expect(capturedKey, 'gs_health_test_anon_key_fixture');
      expect(capturedDebug, isTrue);
      expect(SupabaseService.isInitialized, isTrue);
      expect(SupabaseService.initializedUrl, 'https://ojinzcdldwugpnxrnjcq.supabase.co');
      expect(SupabaseService.lastInitError, isNull);

      // Also verify Android emulator baseUrl resolves to 10.0.2.2:5000
      final androidDebugUrl = ApiConstants.resolveBaseUrl(
        isRelease: false,
        isDebug: true,
        isWeb: false,
        platform: TargetPlatform.android,
        testApiUrl: '',
        localApiUrl: '',
      );
      expect(androidDebugUrl, 'http://10.0.2.2:5000/api/v1');
    });

    test('4. Release mode remains strictly locked to production Render and production Supabase', () async {
      String? capturedUrl;

      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        capturedUrl = url;
      };

      final releaseBaseUrl = ApiConstants.resolveBaseUrl(
        isRelease: true,
        isDebug: false,
        isWeb: false,
        platform: TargetPlatform.android,
        testApiUrl: 'https://dentaguru-backend-test.onrender.com/api/v1',
        localApiUrl: 'http://10.0.2.2:5000/api/v1',
      );
      expect(releaseBaseUrl, ApiConstants.liveBackendUrl);
      expect(releaseBaseUrl, 'https://dentaguru-backend.onrender.com/api/v1');

      await SupabaseService.initialize(
        isReleaseOverride: true,
        isDebugOverride: false,
        isWebOverride: false,
        platformOverride: TargetPlatform.android,
        testApiUrlOverride: 'http://10.0.2.2:5000/api/v1',
        testSupabaseUrlOverride: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
        testSupabaseAnonKeyOverride: 'gs_health_test_anon_key_fixture',
      );

      expect(capturedUrl, 'https://fommrwxpqzkcktweosgp.supabase.co');
      expect(SupabaseService.isInitialized, isTrue);
    });

    test('5. fetchClinics uses ApiConstants.baseUrl only and has no hardcoded localhost fallback', () async {
      final requestedUris = <Uri>[];
      final mockSuccessClient = MockClient((request) async {
        requestedUris.add(request.url);
        return http.Response(
          jsonEncode({
            'clinics': [
              {'id': 'c1', 'clinic_name': 'GS Test Clinic'}
            ]
          }),
          200,
        );
      });

      final clinics = await ApiService().fetchClinics(client: mockSuccessClient);
      expect(clinics.length, 1);
      expect(requestedUris.length, 1);
      expect(requestedUris.first.toString(), '${ApiConstants.baseUrl}/clinics');

      // When the configured API fails, fetchClinics must NOT retry http://localhost:5000/api/v1/clinics
      final failedAttemptUris = <Uri>[];
      final mockFailClient = MockClient((request) async {
        failedAttemptUris.add(request.url);
        throw const SocketException('Simulated network failure');
      });

      final emptyResult = await ApiService().fetchClinics(client: mockFailClient);
      expect(emptyResult, isEmpty);
      expect(failedAttemptUris.length, 1);
      expect(failedAttemptUris.first.toString(), '${ApiConstants.baseUrl}/clinics');

      // Static source check confirming the hardcoded localhost fallback was removed
      final apiServiceSource = File('lib/core/services/api_service.dart').readAsStringSync();
      expect(apiServiceSource.contains('http://localhost:5000/api/v1/clinics'), isFalse);
    });

    test('6. Staging TEST_API_URL resolves cloud testing URL without localhost fallback in requestOtp/verifyOtp', () async {
      final stagingUrl = ApiConstants.resolveBaseUrl(
        isRelease: false,
        isDebug: true,
        isWeb: true,
        platform: TargetPlatform.android,
        testApiUrl: '${ApiConstants.stagingBackendUrl}/',
        localApiUrl: '',
      );
      expect(stagingUrl, 'https://dentaguru-backend-test.onrender.com/api/v1');

      ApiConstants.debugBaseUrlOverride = stagingUrl;
      ApiConstants.debugAllowOnScreenOtpOverride = true;
      ApiConstants.debugStagingOtpAccessKeyOverride = 'staging_qa_secret_key_example_2026!';
      expect(ApiConstants.isUsingLocalhostBackend, isFalse);

      final otpCandidates = ApiService.candidateEndpointUrls('/auth/otp/request');
      expect(otpCandidates.length, 1);
      expect(
        otpCandidates.first.toString(),
        'https://dentaguru-backend-test.onrender.com/api/v1/auth/otp/request',
      );
      expect(otpCandidates.any((u) => u.host == 'localhost' || u.host == '127.0.0.1'), isFalse);

      // Staging requestOtp calls ONLY staging backend with x-staging-otp-key & returns on-screen OTP for any valid phone
      final attemptedUrls = <Uri>[];
      final capturedHeaders = <Map<String, String>>[];
      final stagingOtpClient = MockClient((request) async {
        attemptedUrls.add(request.url);
        capturedHeaders.add(request.headers);
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Verification code ready on screen (testing mode).',
            'otp': '654321',
            'deliveryMode': 'on_screen',
            'isAdmin': false,
          }),
          200,
        );
      });

      final otpResult = await ApiService().requestOtp(
        phone: '9888877777',
        client: stagingOtpClient,
      );
      expect(otpResult['success'], isTrue);
      expect(otpResult['deliveryMode'], 'on_screen');
      expect(otpResult['otp'], '654321');
      expect(attemptedUrls.length, 1);
      expect(
        attemptedUrls.first.toString(),
        'https://dentaguru-backend-test.onrender.com/api/v1/auth/otp/request',
      );
      expect(capturedHeaders.first['x-staging-otp-key'], 'staging_qa_secret_key_example_2026!');

      // Release builds and production URLs MUST NEVER emit or send STAGING_OTP_ACCESS_KEY
      expect(
        ApiConstants.resolveStagingOtpAccessKey(
          isRelease: true,
          allowOnScreenOtp: true,
          baseUrlOverride: stagingUrl,
          stagingOtpAccessKey: 'staging_qa_secret_key_example_2026!',
        ),
        isEmpty,
      );
      expect(
        ApiConstants.resolveStagingOtpAccessKey(
          isRelease: false,
          allowOnScreenOtp: true,
          baseUrlOverride: ApiConstants.liveBackendUrl,
          stagingOtpAccessKey: 'staging_qa_secret_key_example_2026!',
        ),
        isEmpty,
      );

      // On network failure against cloud staging URL, must NOT retry localhost or generate local fake OTP
      final failedUrls = <Uri>[];
      final failClient = MockClient((request) async {
        failedUrls.add(request.url);
        throw const SocketException('Staging unreachable');
      });

      final failResult = await ApiService().requestOtp(
        phone: '9888877777',
        client: failClient,
      );
      expect(failResult['success'], isFalse);
      expect(failResult['otp'], isNull);
      expect(failResult['message'], contains('Unable to reach testing OTP backend'));
      expect(failedUrls.length, 1);
      expect(failedUrls.first.host, 'dentaguru-backend-test.onrender.com');
    });

    test('7. Profile mode fails closed when TEST_API_URL is missing, empty, malformed, or production', () {
      for (final badApiUrl in <String>['', '   ']) {
        expect(
          () => ApiConstants.resolveBaseUrl(
            isRelease: false,
            isDebug: false,
            isWeb: false,
            platform: TargetPlatform.android,
            testApiUrl: badApiUrl,
            localApiUrl: 'http://10.0.2.2:5000/api/v1',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('Profile Isolation Error'),
                contains('TEST_API_URL'),
                contains('Refusing to fall back to production backend'),
              ),
            ),
          ),
        );
      }

      for (final malformedUrl in <String>[
        'dentaguru-backend-test.onrender.com/api/v1',
        'ftp://dentaguru-backend-test.onrender.com/api/v1',
        'https://',
        'not a valid url',
      ]) {
        expect(
          () => ApiConstants.resolveBaseUrl(
            isRelease: false,
            isDebug: false,
            isWeb: false,
            platform: TargetPlatform.android,
            testApiUrl: malformedUrl,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('valid HTTP(S) URL'),
            ),
          ),
        );
      }

      for (final prodApiUrl in <String>[
        ApiConstants.liveBackendUrl,
        'https://DENTAGURU-BACKEND.ONRENDER.COM/api/v1/',
        'http://dentaguru-backend.onrender.com/api/v1',
      ]) {
        expect(
          () => ApiConstants.resolveBaseUrl(
            isRelease: false,
            isDebug: false,
            isWeb: false,
            platform: TargetPlatform.android,
            testApiUrl: prodApiUrl,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('cannot target the production backend URL'),
            ),
          ),
        );

        // Debug mode also refuses explicit production backend override
        expect(
          () => ApiConstants.resolveBaseUrl(
            isRelease: false,
            isDebug: true,
            isWeb: false,
            platform: TargetPlatform.android,
            testApiUrl: prodApiUrl,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('cannot target the production backend URL'),
            ),
          ),
        );
      }
    });

    test('8. Profile mode requires valid non-production Supabase credentials and rejects production/malformed/missing values', () async {
      bool initializerCalled = false;
      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        initializerCalled = true;
      };

      // Missing TEST_API_URL in profile mode blocks Supabase initialization even with valid staging credentials
      final validStagingAnonJwt = buildSyntheticTestJwt(ref: ApiConstants.stagingSupabaseProjectRef);
      await expectLater(
        () => SupabaseService.initialize(
          isReleaseOverride: false,
          isDebugOverride: false,
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          testApiUrlOverride: '',
          testSupabaseUrlOverride: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
          testSupabaseAnonKeyOverride: validStagingAnonJwt,
        ),
        throwsA(isA<StateError>()),
      );

      // Missing or empty TEST_SUPABASE_URL / TEST_SUPABASE_ANON_KEY fails closed (never falls back to prod Supabase)
      for (final pair in <(String, String)>[
        ('', ''),
        ('https://ojinzcdldwugpnxrnjcq.supabase.co', '   '),
        ('   ', validStagingAnonJwt),
      ]) {
        await expectLater(
          () => SupabaseService.initialize(
            isReleaseOverride: false,
            isDebugOverride: false,
            isWebOverride: false,
            platformOverride: TargetPlatform.android,
            testApiUrlOverride: ApiConstants.stagingBackendUrl,
            testSupabaseUrlOverride: pair.$1,
            testSupabaseAnonKeyOverride: pair.$2,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('Profile Isolation Error'),
                contains('Refusing to fall back to production Supabase'),
              ),
            ),
          ),
        );
      }

      // Malformed TEST_SUPABASE_URL fails closed
      for (final badSbUrl in <String>['ojinzcdldwugpnxrnjcq.supabase.co', 'ftp://ojinzcdldwugpnxrnjcq.supabase.co', 'https://']) {
        await expectLater(
          () => SupabaseService.initialize(
            isReleaseOverride: false,
            isDebugOverride: false,
            isWebOverride: false,
            platformOverride: TargetPlatform.android,
            testApiUrlOverride: ApiConstants.stagingBackendUrl,
            testSupabaseUrlOverride: badSbUrl,
            testSupabaseAnonKeyOverride: validStagingAnonJwt,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('valid HTTP(S) Supabase project URL'),
            ),
          ),
        );
      }

      // Production Supabase project ref (mixed case) or production anon key rejected in profile mode
      await expectLater(
        () => SupabaseService.initialize(
          isReleaseOverride: false,
          isDebugOverride: false,
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          testApiUrlOverride: ApiConstants.stagingBackendUrl,
          testSupabaseUrlOverride: 'https://FOMMRWXPQZKCKTWEOSGP.supabase.co',
          testSupabaseAnonKeyOverride: validStagingAnonJwt,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('Profile Isolation Error'),
              contains('fommrwxpqzkcktweosgp'),
            ),
          ),
        ),
      );

      final prodConfig = ApiConstants.resolveSupabaseConfig(
        isRelease: true,
        isDebug: false,
      );
      await expectLater(
        () => SupabaseService.initialize(
          isReleaseOverride: false,
          isDebugOverride: false,
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          testApiUrlOverride: ApiConstants.stagingBackendUrl,
          testSupabaseUrlOverride: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
          testSupabaseAnonKeyOverride: prodConfig.anonKey,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('fommrwxpqzkcktweosgp'),
          ),
        ),
      );

      // Other non-production Supabase project or spoofed URL rejected in profile mode
      for (final otherNonProdUrl in <String>[
        'https://otherstagingproj99.supabase.co',
        'https://ojinzcdldwugpnxrnjcq.evil-proxy.example',
        'http://ojinzcdldwugpnxrnjcq.supabase.co',
      ]) {
        await expectLater(
          () => SupabaseService.initialize(
            isReleaseOverride: false,
            isDebugOverride: false,
            isWebOverride: false,
            platformOverride: TargetPlatform.android,
            testApiUrlOverride: ApiConstants.stagingBackendUrl,
            testSupabaseUrlOverride: otherNonProdUrl,
            testSupabaseAnonKeyOverride: validStagingAnonJwt,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('Profile Isolation Error'),
                contains(ApiConstants.stagingSupabaseProjectRef),
              ),
            ),
          ),
        );
      }

      // Mismatched staging URL + anon key (different non-prod ref, rotated prod JWT, service_role JWT, or invalid JWT) rejected without exposing token
      final otherProjectJwt = buildSyntheticTestJwt(ref: 'otherstagingproj99');
      final syntheticProdJwt = buildSyntheticTestJwt(ref: ApiConstants.productionSupabaseProjectRef);
      final serviceRoleStagingJwt = buildSyntheticTestJwt(ref: ApiConstants.stagingSupabaseProjectRef, role: 'service_role');
      final missingRefJwt = buildSyntheticTestJwt(ref: ApiConstants.stagingSupabaseProjectRef, omitRef: true);

      for (final badAnonKey in <String>[
        otherProjectJwt,
        syntheticProdJwt,
        serviceRoleStagingJwt,
        missingRefJwt,
        'not-a-valid-jwt-token',
      ]) {
        await expectLater(
          () => SupabaseService.initialize(
            isReleaseOverride: false,
            isDebugOverride: false,
            isWebOverride: false,
            platformOverride: TargetPlatform.android,
            testApiUrlOverride: ApiConstants.stagingBackendUrl,
            testSupabaseUrlOverride: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
            testSupabaseAnonKeyOverride: badAnonKey,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('Profile Isolation Error'),
                isNot(contains(badAnonKey)),
              ),
            ),
          ),
        );
      }

      expect(initializerCalled, isFalse);

      // Valid staging configuration in profile mode initializes ONLY staging backend & staging Supabase
      String? capturedUrl;
      String? capturedKey;
      bool? capturedDebug;
      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        capturedUrl = url;
        capturedKey = anonKey;
        capturedDebug = debug;
      };

      final resolvedBase = ApiConstants.resolveBaseUrl(
        isRelease: false,
        isDebug: false,
        isWeb: false,
        platform: TargetPlatform.android,
        testApiUrl: 'https://dentaguru-backend-test.onrender.com/api/v1/',
      );
      expect(resolvedBase, 'https://dentaguru-backend-test.onrender.com/api/v1');

      await SupabaseService.initialize(
        isReleaseOverride: false,
        isDebugOverride: false,
        isWebOverride: false,
        platformOverride: TargetPlatform.android,
        testApiUrlOverride: ApiConstants.stagingBackendUrl,
        testSupabaseUrlOverride: 'https://ojinzcdldwugpnxrnjcq.supabase.co/',
        testSupabaseAnonKeyOverride: validStagingAnonJwt,
      );

      expect(capturedUrl, 'https://ojinzcdldwugpnxrnjcq.supabase.co');
      expect(capturedKey, validStagingAnonJwt);
      expect(capturedDebug, isFalse);
      expect(SupabaseService.isInitialized, isTrue);
      expect(SupabaseService.initializedUrl, 'https://ojinzcdldwugpnxrnjcq.supabase.co');
    });

    test('Dedicated Android staging flavor resolves strictly to staging backend & Supabase and rejects production mixing', () async {
      final String validStagingAnonJwt = buildSyntheticTestJwt(
        ref: 'ojinzcdldwugpnxrnjcq',
        role: 'anon',
      );
      final String fakeProdAnonJwt = buildSyntheticTestJwt(
        ref: 'fommrwxpqzkcktweosgp',
        role: 'anon',
      );

      // 1. Staging flavor in release mode resolves strictly to staging backend
      expect(
        ApiConstants.resolveBaseUrl(
          isRelease: true,
          isStagingFlavor: true,
          isDebug: false,
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        'https://dentaguru-backend-test.onrender.com/api/v1',
      );

      // 2. Staging flavor rejects production backend URL override
      expect(
        () => ApiConstants.resolveBaseUrl(
          isRelease: true,
          isStagingFlavor: true,
          isDebug: false,
          isWeb: false,
          platform: TargetPlatform.android,
          testApiUrl: 'https://dentaguru-backend.onrender.com/api/v1',
        ),
        throwsA(isA<StateError>()),
      );

      // 3. Staging flavor resolves valid staging Supabase and rejects production Supabase
      final stagingCfg = ApiConstants.resolveSupabaseConfig(
        isRelease: true,
        isStagingFlavor: true,
        isDebug: false,
        isWeb: false,
        platform: TargetPlatform.android,
        testApiUrl: ApiConstants.stagingBackendUrl,
        testSupabaseUrl: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
        testSupabaseAnonKey: validStagingAnonJwt,
      );
      expect(stagingCfg.url, 'https://ojinzcdldwugpnxrnjcq.supabase.co');
      expect(stagingCfg.anonKey, validStagingAnonJwt);

      expect(
        () => ApiConstants.resolveSupabaseConfig(
          isRelease: true,
          isStagingFlavor: true,
          isDebug: false,
          isWeb: false,
          platform: TargetPlatform.android,
          testApiUrl: ApiConstants.stagingBackendUrl,
          testSupabaseUrl: 'https://fommrwxpqzkcktweosgp.supabase.co',
          testSupabaseAnonKey: fakeProdAnonJwt,
        ),
        throwsA(isA<StateError>()),
      );

      // 4. Staging OTP key works only when staging flavor + allowOnScreenOtp + staging backend
      expect(
        ApiConstants.resolveStagingOtpAccessKey(
          isRelease: true,
          isStagingFlavor: true,
          allowOnScreenOtp: true,
          stagingOtpAccessKey: 'staging-qa-key',
        ),
        'staging-qa-key',
      );
      expect(
        ApiConstants.resolveStagingOtpAccessKey(
          isRelease: true,
          isStagingFlavor: true,
          allowOnScreenOtp: false,
          stagingOtpAccessKey: 'staging-qa-key',
        ),
        '',
      );
      expect(
        ApiConstants.resolveStagingOtpAccessKey(
          isRelease: true,
          isStagingFlavor: false,
          allowOnScreenOtp: true,
          stagingOtpAccessKey: 'staging-qa-key',
        ),
        '',
      );

      // 5. Production flavor (isStagingFlavor: false) remains strictly locked to production in release mode
      expect(
        ApiConstants.resolveBaseUrl(
          isRelease: true,
          isStagingFlavor: false,
          isDebug: false,
          isWeb: false,
          platform: TargetPlatform.android,
          testApiUrl: ApiConstants.stagingBackendUrl,
        ),
        'https://dentaguru-backend.onrender.com/api/v1',
      );

      // 6. SupabaseService.initialize with staging flavor override uses staging URL only
      String? initUrl;
      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        initUrl = url;
      };
      await SupabaseService.initialize(
        isReleaseOverride: true,
        isStagingFlavorOverride: true,
        isDebugOverride: false,
        isWebOverride: false,
        platformOverride: TargetPlatform.android,
        testApiUrlOverride: ApiConstants.stagingBackendUrl,
        testSupabaseUrlOverride: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
        testSupabaseAnonKeyOverride: validStagingAnonJwt,
      );
      expect(initUrl, 'https://ojinzcdldwugpnxrnjcq.supabase.co');
      expect(SupabaseService.initializedUrl, 'https://ojinzcdldwugpnxrnjcq.supabase.co');
    });

    test('Chrome Web and Android APK share staging backend URL with zero localhost:5000 fallback', () async {
      final String validStagingAnonJwt = buildSyntheticTestJwt(
        ref: 'ojinzcdldwugpnxrnjcq',
        role: 'anon',
      );

      // 1. Chrome Web debug mode without TEST_API_URL defaults to staging backend (never localhost:5000)
      final webDebugDefault = ApiConstants.resolveBaseUrl(
        isRelease: false,
        isDebug: true,
        isWeb: true,
        platform: TargetPlatform.windows,
        testApiUrl: '',
        localApiUrl: '',
      );
      expect(webDebugDefault, 'https://dentaguru-backend-test.onrender.com/api/v1');
      expect(webDebugDefault.contains('localhost:5000'), isFalse);
      expect(webDebugDefault.contains('127.0.0.1:5000'), isFalse);

      // 2. Chrome Web staging release build (APP_ENV=staging -> isStagingFlavor: true) resolves strictly to staging backend & staging Supabase
      final webStagingRelease = ApiConstants.resolveBaseUrl(
        isRelease: true,
        isStagingFlavor: true,
        isDebug: false,
        isWeb: true,
        platform: TargetPlatform.windows,
        testApiUrl: ApiConstants.stagingBackendUrl,
      );
      expect(webStagingRelease, 'https://dentaguru-backend-test.onrender.com/api/v1');

      final webStagingSupa = ApiConstants.resolveSupabaseConfig(
        isRelease: true,
        isStagingFlavor: true,
        isDebug: false,
        isWeb: true,
        platform: TargetPlatform.windows,
        testApiUrl: ApiConstants.stagingBackendUrl,
        testSupabaseUrl: 'https://ojinzcdldwugpnxrnjcq.supabase.co',
        testSupabaseAnonKey: validStagingAnonJwt,
      );
      expect(webStagingSupa.url, 'https://ojinzcdldwugpnxrnjcq.supabase.co');
      expect(webStagingSupa.anonKey, validStagingAnonJwt);

      // 3. Verify OTP request & verify on Web staging hit staging backend only (never localhost:5000)
      ApiConstants.debugBaseUrlOverride = webStagingRelease;
      ApiConstants.debugAllowOnScreenOtpOverride = true;
      ApiConstants.debugStagingOtpAccessKeyOverride = 'staging-web-apk-key';
      expect(ApiConstants.isUsingLocalhostBackend, isFalse);

      final hitUrls = <Uri>[];
      final mockWebClient = MockClient((request) async {
        hitUrls.add(request.url);
        if (request.url.path.endsWith('/auth/otp/request')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'otp': '123456',
              'deliveryMode': 'on_screen',
              'message': 'OTP ready on screen',
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/auth/otp/verify')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'token': 'jwt_staging_token',
              'refreshToken': 'refresh_staging_token',
              'user': {
                'id': 'coord-1',
                'name': 'District Coordinator',
                'phone': '9111100005',
                'role': 'sub_admin',
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': false}), 404);
      });

      final otpRes = await ApiService().requestOtp(phone: '9111100005', client: mockWebClient);
      expect(otpRes['success'], isTrue);
      expect(otpRes['otp'], '123456');

      final verifyRes = await ApiService().verifyOtp(phone: '9111100005', code: '123456', client: mockWebClient);
      expect(verifyRes['success'], isTrue);
      expect(verifyRes['user']['role'], 'sub_admin');

      expect(hitUrls.length, 2);
      for (final uri in hitUrls) {
        expect(uri.host, 'dentaguru-backend-test.onrender.com');
        expect(uri.toString().contains('localhost'), isFalse);
        expect(uri.toString().contains('127.0.0.1'), isFalse);
      }
    });
  });
}
