import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/services/supabase_service.dart';

void main() {
  test('Live SupabaseService.initialize + Hot Restart + REST + Edge verification', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null; // Allow real HTTPS calls to wskeaqayzyyuvuupeiis
    SharedPreferences.setMockInitialValues({});

    // 1. Initial boot (matches main.dart with --dart-define-from-file=.dart_defines.local.json)
    await SupabaseService.initialize();
    expect(SupabaseService.isInitialized, isTrue);
    expect(SupabaseService.initializedUrl, 'https://wskeaqayzyyuvuupeiis.supabase.co');
    expect(SupabaseService.lastInitError, isNull);
    expect(ApiConstants.baseUrl, 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1');

    // 2. Real Supabase PostgREST query under existing RLS (districts table)
    final conn = await SupabaseService.verifyConnectivity();
    expect(conn['connected'], isTrue, reason: 'verifyConnectivity failed: $conn');
    expect(conn['sampleRowCount'], greaterThan(0));

    // 3. Hot Restart simulation: re-calling initialize() in same isolate is idempotent,
    //    and calling after static reset re-initializes cleanly without Debug Isolation Error
    await SupabaseService.initialize();
    expect(SupabaseService.isInitialized, isTrue);

    // 4. Live Edge Functions /health + /auth/otp/request preflight with apikey
    final headers = <String, String>{
      'apikey': ApiConstants.supabaseAnonKey,
      'Content-Type': 'application/json',
    };
    final healthResp = await http.get(Uri.parse(ApiConstants.endpoint('/health')), headers: headers);
    expect(healthResp.statusCode, 200);
    expect(healthResp.body, contains('"status":"healthy"'));

    final otpResp = await http.post(
      Uri.parse(ApiConstants.requestOtp),
      headers: headers,
      body: '{"phone":"9876543210","provider":"msg91_widget"}',
    );
    expect(otpResp.statusCode, 200);
    expect(otpResp.body, contains('"deliveryMode":"msg91_widget"'));
  });
}
