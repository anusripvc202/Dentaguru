import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/services/supabase_service.dart';
import 'package:dentaguru/core/utils/edge_function_router.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    ApiConstants.debugBaseUrlOverride = null;
    SupabaseService.resetForTesting();
  });

  group('Supabase Edge Functions Frontend Routing Integration', () {
    test('1. ApiConstants exposes target wskeaqayzyyuvuupeiis Edge Functions constants', () {
      expect(ApiConstants.edgeSupabaseProjectRef, 'wskeaqayzyyuvuupeiis');
      expect(ApiConstants.edgeSupabaseUrl, 'https://wskeaqayzyyuvuupeiis.supabase.co');
      expect(
        ApiConstants.edgeFunctionsBaseUrl,
        'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1',
      );
      expect(
        ApiConstants.edgeApiGatewayUrl,
        'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/api',
      );
    });

    test('2. Modular EdgeFunctionRouter routes every GS Health domain path to its exact Edge Function', () {
      const base = 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1';

      final cases = <String, String>{
        '/auth/login': '$base/auth/login',
        '/auth/otp/request': '$base/auth/otp/request',
        '/auth/otp/verify': '$base/auth/otp/verify',
        '/auth/msg91/verify-access-token': '$base/auth/msg91/verify-access-token',
        '/admin/patients': '$base/auth/admin/patients',
        '/admin/sub-admins': '$base/auth/admin/sub-admins',
        '/doctor/patients': '$base/auth/doctor/patients',
        '/appointments': '$base/appointments',
        '/appointments/abc/accept': '$base/appointments/abc/accept',
        '/notifications/read-all': '$base/appointments/notifications/read-all',
        '/scheduling/rules': '$base/appointments/scheduling/rules',
        '/visits-calendar/doctor': '$base/appointments/visits-calendar/doctor',
        '/doctor-availability/settings': '$base/availability/doctor-availability/settings',
        '/patient/doctor-preferences': '$base/availability/patient/doctor-preferences',
        '/clinics': '$base/clinics',
        '/dentists': '$base/clinics/dentists',
        '/doctors/languages': '$base/clinics/doctors/languages',
        '/admin/dentists': '$base/clinics/admin/dentists',
        '/patient/my-doctors': '$base/clinics/patient/my-doctors',
        '/clinic/patients': '$base/clinics/clinic/patients',
        '/patient/problem-requests': '$base/problem-requests/patient/problem-requests',
        '/dentist/assigned-requests': '$base/problem-requests/dentist/assigned-requests',
        '/admin/problem-requests': '$base/problem-requests/admin/problem-requests',
        '/referrals/my-referrals': '$base/referrals/my-referrals',
        '/referrals/r1/attachments': '$base/referrals/r1/attachments',
        '/webhooks/whatsapp': '$base/referrals/webhooks/whatsapp',
        '/records': '$base/records',
        '/records/rec1/access': '$base/records/rec1/access',
        '/chat/conversations': '$base/chat/conversations',
        '/upload': '$base/upload',
        '/upload/signed-url': '$base/upload/signed-url',
        '/verification/my-status': '$base/verification/my-status',
        '/admin/dentists/verification': '$base/verification/admin/dentists/verification',
        '/admin/clinics/c1/verify': '$base/verification/admin/clinics/c1/verify',
        '/districts': '$base/districts',
        '/coordinator/dashboard': '$base/districts/coordinator/dashboard',
        '/patient-assignments/history': '$base/assignments/patient-assignments/history',
        '/admin/reports/districts': '$base/assignments/admin/reports/districts',
        '/specialties': '$base/specialties',
        '/triage/analyze': '$base/specialties/triage/analyze',
        '/locations/autocomplete': '$base/locations/autocomplete',
        '/admin/dashboard-metrics': '$base/admin/dashboard-metrics',
        '/admin/activity-calendar/day': '$base/admin/activity-calendar/day',
        '/admin/data-export/preview': '$base/admin/data-export/preview',
        '/health': '$base/health',
        '/gs-health': '$base/health/gs-health',
      };

      for (final entry in cases.entries) {
        final built = EdgeFunctionRouter.buildEndpointUri(base, entry.key);
        expect(built.toString(), entry.value, reason: 'Failed for path ${entry.key}');
        // Rewriting an already-rewritten URI must be idempotent
        expect(EdgeFunctionRouter.rewriteUriForEdgeFunctions(built).toString(), entry.value);
      }
    });

    test('3. Unified /functions/v1/api gateway and legacy /api/v1 Express URLs remain untouched', () {
      final apiGateway = Uri.parse('https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/api/dentists?page=1');
      expect(EdgeFunctionRouter.rewriteUriForEdgeFunctions(apiGateway).toString(), apiGateway.toString());

      final legacyExpress = Uri.parse('https://dentaguru-backend-test.onrender.com/api/v1/dentists?page=1');
      expect(EdgeFunctionRouter.rewriteUriForEdgeFunctions(legacyExpress).toString(), legacyExpress.toString());
    });

    test('4. ApiConstants.endpoint integrates seamlessly when debugBaseUrlOverride targets Edge Functions', () {
      ApiConstants.debugBaseUrlOverride = ApiConstants.edgeFunctionsBaseUrl;
      expect(ApiConstants.isUsingEdgeFunctions, isTrue);
      expect(ApiConstants.login, 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/login');
      expect(ApiConstants.clinics, 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/clinics');
      expect(
        ApiConstants.endpoint('/dentists'),
        'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/clinics/dentists',
      );
    });

    test('5. SupabaseService initializes cleanly in debug mode for wskeaqayzyyuvuupeiis without fallback to prod', () async {
      String? capturedUrl;
      SupabaseService.debugSupabaseInitializer = ({
        required String url,
        required String anonKey,
        required bool debug,
      }) async {
        capturedUrl = url;
      };

      await SupabaseService.initialize(
        isReleaseOverride: false,
        isStagingFlavorOverride: false,
        isDebugOverride: true,
        isWebOverride: false,
        platformOverride: TargetPlatform.android,
        testApiUrlOverride: 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1',
        testSupabaseUrlOverride: 'https://wskeaqayzyyuvuupeiis.supabase.co',
        testSupabaseAnonKeyOverride: 'synthetic_edge_anon_fixture_key',
      );

      expect(capturedUrl, 'https://wskeaqayzyyuvuupeiis.supabase.co');
      expect(SupabaseService.isInitialized, isTrue);
      expect(SupabaseService.initializedUrl, 'https://wskeaqayzyyuvuupeiis.supabase.co');
      expect(SupabaseService.lastInitError, isNull);

      // verifyConnectivity reports uninitialized cleanly when reset
      SupabaseService.resetForTesting();
      final uninitCheck = await SupabaseService.verifyConnectivity();
      expect(uninitCheck['connected'], isFalse);
      expect(uninitCheck['initialized'], isFalse);
    });
  });
}
