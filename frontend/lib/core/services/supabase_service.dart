import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../constants/api_constants.dart';

/// Supabase Service — Single OTP Authority for Email Authentication via Resend Custom SMTP
class SupabaseService {
  static final SupabaseService _instance = SupabaseService._internal();
  factory SupabaseService() => _instance;
  SupabaseService._internal();

  static bool _isInitialized = false;
  static String? _initializedUrl;
  static String? _lastInitError;

  /// Updated by ApiService when backend explicitly signals `deliveryMode == 'on_screen'`
  /// vs real SMS/email delivery modes.
  static bool activeOnScreenTestingMode = false;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String email)? debugSendEmailOtpOverride;

  String? _activeRealtimeToken;
  DateTime? _activeRealtimeExpiresAt;
  Timer? _realtimeRefreshTimer;
  int _realtimeSetAuthCount = 0;

  static bool get isInitialized => _isInitialized;
  static String? get initializedUrl => _initializedUrl;
  static String? get lastInitError => _lastInitError;

  String? get activeRealtimeToken => _activeRealtimeToken;
  DateTime? get activeRealtimeExpiresAt => _activeRealtimeExpiresAt;

  @visibleForTesting
  int get realtimeSetAuthCallCount => _realtimeSetAuthCount;

  @visibleForTesting
  static void Function(String token)? debugOnRealtimeSetAuth;

  @visibleForTesting
  static Future<void> Function({
    required String url,
    required String anonKey,
    required bool debug,
  })? debugSupabaseInitializer;

  @visibleForTesting
  static void resetForTesting() {
    _instance.clearRealtimeAuth();
    _instance._realtimeSetAuthCount = 0;
    debugOnRealtimeSetAuth = null;
    _isInitialized = false;
    _initializedUrl = null;
    _lastInitError = null;
    debugSupabaseInitializer = null;
  }

  static Future<void> _defaultSupabaseInit({
    required String url,
    required String anonKey,
    required bool debug,
  }) async {
    await Supabase.initialize(
      url: url,
      publishableKey: anonKey,
      debug: debug,
    );
  }

  /// Initialize Supabase client connected exclusively to wskeaqayzyyuvuupeiis
  /// (with build-time validation rejecting service_role keys and deprecated project refs).
  static Future<void> initialize({
    @visibleForTesting bool? isReleaseOverride,
    @visibleForTesting bool? isStagingFlavorOverride,
    @visibleForTesting bool? isDebugOverride,
    @visibleForTesting bool? isWebOverride,
    @visibleForTesting TargetPlatform? platformOverride,
    @visibleForTesting String? testApiUrlOverride,
    @visibleForTesting String? localApiUrlOverride,
    @visibleForTesting String? testSupabaseUrlOverride,
    @visibleForTesting String? testSupabaseAnonKeyOverride,
  }) async {
    final bool effectiveRelease = isReleaseOverride ?? kReleaseMode;
    final bool effectiveStagingFlavor = isStagingFlavorOverride ?? ApiConstants.isStagingFlavorBuild;
    final bool effectiveDebug = isDebugOverride ?? kDebugMode;

    final ({String url, String anonKey}) config;
    try {
      if (isStagingFlavorOverride == null && ApiConstants.isStagingFlavorBuild) {
        config = (
          url: ApiConstants.supabaseUrl,
          anonKey: ApiConstants.supabaseAnonKey,
        );
      } else {
        config = ApiConstants.resolveSupabaseConfig(
          isRelease: effectiveRelease,
          isStagingFlavor: effectiveStagingFlavor,
          isDebug: effectiveDebug,
          isWeb: isWebOverride ?? kIsWeb,
          platform: platformOverride,
          testApiUrl: testApiUrlOverride ?? const String.fromEnvironment('TEST_API_URL', defaultValue: ''),
          localApiUrl: localApiUrlOverride ?? const String.fromEnvironment('LOCAL_API_URL', defaultValue: ''),
          testSupabaseUrl: testSupabaseUrlOverride ?? const String.fromEnvironment('TEST_SUPABASE_URL', defaultValue: ''),
          testSupabaseAnonKey: testSupabaseAnonKeyOverride ?? const String.fromEnvironment('TEST_SUPABASE_ANON_KEY', defaultValue: ''),
        );
      }
    } on StateError catch (e) {
      _isInitialized = false;
      _initializedUrl = null;
      _lastInitError = e.message;
      debugPrint('❌ ${e.message}');
      if (!effectiveRelease) {
        debugPrint(
          '👉 Fix: Run with --dart-define=TEST_SUPABASE_URL=... --dart-define=TEST_SUPABASE_ANON_KEY=... '
          'or --dart-define-from-file=.dart_defines.local.json (never commit keys to Git).',
        );
      }
      rethrow;
    }

    if (_isInitialized &&
        _initializedUrl == config.url &&
        debugSupabaseInitializer == null) {
      return;
    }

    try {
      final initializer = debugSupabaseInitializer ?? _defaultSupabaseInit;
      await initializer(
        url: config.url,
        anonKey: config.anonKey,
        debug: effectiveDebug,
      );
      _isInitialized = true;
      _initializedUrl = config.url;
      _lastInitError = null;
      final host = Uri.tryParse(config.url)?.host ?? 'configured';
      debugPrint('⚡ Supabase Client initialized successfully (host: $host).');
    } catch (e) {
      // Handle rare "already initialized" plugin race gracefully without masking real failures
      if (e.toString().toLowerCase().contains('already initialized')) {
        _isInitialized = true;
        _initializedUrl = config.url;
        _lastInitError = null;
        return;
      }
      _isInitialized = false;
      _initializedUrl = null;
      _lastInitError = 'Supabase initialization failed.';
      debugPrint('⚠️ Supabase Initialization notice: $e');
      rethrow;
    }
  }

  /// Get active Supabase client instance
  SupabaseClient get client => Supabase.instance.client;

  /// Safely read the current Supabase client without throwing when Supabase
  /// has not been initialized (e.g., isolated local-backend-only debug runs or tests).
  static SupabaseClient? get safeClient {
    if (!_isInitialized) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Safely read the current Supabase Auth user without throwing when Supabase
  /// has not been initialized (e.g., isolated local-backend-only debug runs or tests).
  static User? get safeCurrentUser {
    if (!_isInitialized) return null;
    try {
      return Supabase.instance.client.auth.currentUser;
    } catch (_) {
      return null;
    }
  }

  /// Safe, non-mutating connectivity check verifying that the initialized Supabase client
  /// can reach a publicly readable table under existing RLS policies.
  static Future<Map<String, dynamic>> verifyConnectivity() async {
    final sb = safeClient;
    if (!_isInitialized || sb == null) {
      return {
        'connected': false,
        'initialized': false,
        'url': _initializedUrl,
        'error': _lastInitError ?? 'Supabase client is not initialized.',
      };
    }
    try {
      final rows = await sb.from('districts').select('id, name').limit(1);
      return {
        'connected': true,
        'initialized': true,
        'url': _initializedUrl,
        'sampleRowCount': (rows as List).length,
      };
    } catch (e) {
      return {
        'connected': false,
        'initialized': true,
        'url': _initializedUrl,
        'error': e.toString(),
      };
    }
  }

  /// Authenticates Supabase Realtime WebSockets using the short-lived backend-minted Supabase JWT
  /// (`sub == public.users.id`, `role == authenticated`) and schedules automatic proactive renewal
  /// prior to expiration without logging or exposing raw JWT values.
  Future<bool> authenticateRealtime({
    required String realtimeToken,
    DateTime? expiresAt,
    Future<({String token, DateTime? expiresAt})?> Function()? onRefreshRequired,
  }) async {
    final cleanToken = realtimeToken.trim();
    if (cleanToken.isEmpty) return false;

    _realtimeRefreshTimer?.cancel();
    _activeRealtimeToken = cleanToken;
    _activeRealtimeExpiresAt = expiresAt;
    _realtimeSetAuthCount += 1;
    debugOnRealtimeSetAuth?.call(cleanToken);

    final sb = safeClient;
    if (sb != null) {
      try {
        await sb.realtime.setAuth(cleanToken);
      } catch (e) {
        debugPrint('⚠️ Supabase Realtime setAuth notice: $e');
      }
    }

    if (expiresAt != null && onRefreshRequired != null) {
      final now = DateTime.now();
      final totalRemaining = expiresAt.difference(now);
      // Renew 5 minutes before expiry (or at 75% of remaining lifetime for short test TTLs)
      final Duration refreshDelay = totalRemaining > const Duration(minutes: 10)
          ? totalRemaining - const Duration(minutes: 5)
          : Duration(milliseconds: (totalRemaining.inMilliseconds * 0.75).round().clamp(200, 300000));

      void scheduleRenewal(Duration delay) {
        _realtimeRefreshTimer?.cancel();
        _realtimeRefreshTimer = Timer(delay, () async {
          if (_activeRealtimeToken == null) return;
          try {
            final refreshed = await onRefreshRequired();
            if (refreshed != null && refreshed.token.trim().isNotEmpty) {
              await authenticateRealtime(
                realtimeToken: refreshed.token,
                expiresAt: refreshed.expiresAt,
                onRefreshRequired: onRefreshRequired,
              );
            } else if (_activeRealtimeToken != null) {
              scheduleRenewal(const Duration(seconds: 30));
            }
          } catch (e) {
            debugPrint('⚠️ Proactive Realtime JWT refresh notice: $e');
            if (_activeRealtimeToken != null) {
              scheduleRenewal(const Duration(seconds: 30));
            }
          }
        });
      }

      scheduleRenewal(refreshDelay);
    }

    return true;
  }

  /// Cancels any scheduled Realtime token refresh and clears the active Realtime auth token on logout.
  void clearRealtimeAuth() {
    _realtimeRefreshTimer?.cancel();
    _realtimeRefreshTimer = null;
    _activeRealtimeToken = null;
    _activeRealtimeExpiresAt = null;
    final sb = safeClient;
    if (sb != null) {
      try {
        sb.realtime.setAuth('');
      } catch (_) {}
    }
  }

  /// Dispatch Email OTP code directly via Supabase Auth (Resend Custom SMTP delivery)
  Future<Map<String, dynamic>> sendEmailOtp(
    String email, {
    bool? isOnScreenTesting,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return {'success': false, 'message': 'Please enter a valid email address.'};
    }

    final bool suppressEmail = isOnScreenTesting == true ||
        (isOnScreenTesting != false &&
            ApiConstants.allowOnScreenOtpDisplay &&
            activeOnScreenTestingMode);
    if (suppressEmail) {
      return {
        'success': true,
        'simulated': true,
        'deliveryMode': 'on_screen',
        'blockedRealEmail': true,
        'message': 'Email OTP suppressed in on-screen testing mode.',
      };
    }

    if (debugSendEmailOtpOverride != null) {
      return debugSendEmailOtpOverride!(cleanEmail);
    }

    try {
      await client.auth.signInWithOtp(
        email: cleanEmail,
        shouldCreateUser: true,
      );

      debugPrint('📩 Supabase Auth Email OTP requested for: $cleanEmail');
      return {'success': true, 'message': 'OTP sent to your email address.'};
    } on AuthException catch (ae) {
      debugPrint('❌ Supabase Auth OTP Exception [${ae.statusCode}]: ${ae.message}');
      final isRateLimit = ae.statusCode == '429' ||
          ae.code == 'over_email_send_rate_limit' ||
          ae.message.toLowerCase().contains('rate limit') ||
          ae.message.toLowerCase().contains('too many');

      if (isRateLimit) {
        return {'success': false, 'message': 'Too many OTP requests. Please try again later.'};
      }
      return {'success': false, 'message': ae.message};
    } catch (e) {
      debugPrint('❌ Supabase Auth OTP error: $e');
      return {'success': false, 'message': 'Unable to send OTP. Please try again.'};
    }
  }

  /// Verify Email OTP code using Supabase Auth
  Future<Map<String, dynamic>> verifyEmailOtp({required String email, required String token}) async {
    final cleanEmail = email.trim();
    final cleanToken = token.trim();

    if (cleanEmail.isEmpty || cleanToken.isEmpty) {
      return {'success': false, 'message': 'Please enter both email and OTP code.'};
    }

    try {
      final AuthResponse response = await client.auth.verifyOTP(
        type: OtpType.email,
        email: cleanEmail,
        token: cleanToken,
      );

      if (response.user != null || response.session != null) {
        debugPrint('🎉 Supabase Email OTP verified successfully for: $cleanEmail');
        return {'success': true, 'message': 'OTP verified successfully.', 'user': response.user};
      }

      return {'success': false, 'message': 'Invalid or expired OTP.'};
    } on AuthException catch (ae) {
      debugPrint('❌ Supabase Verify OTP Exception: ${ae.message}');
      return {'success': false, 'message': 'Invalid or expired OTP.'};
    } catch (e) {
      debugPrint('❌ Supabase Verify OTP Error: $e');
      return {'success': false, 'message': 'Invalid or expired OTP.'};
    }
  }

  /// Dispatch Mobile SMS OTP code via Supabase Auth
  Future<Map<String, dynamic>> sendPhoneOtp(
    String phone, {
    bool? isOnScreenTesting,
  }) async {
    final cleanPhone = phone.trim().replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleanPhone.isEmpty) {
      return {'success': false, 'message': 'Please enter a valid mobile number.'};
    }
    final bool suppressSms = isOnScreenTesting == true ||
        (isOnScreenTesting != false &&
            ApiConstants.allowOnScreenOtpDisplay &&
            activeOnScreenTestingMode);
    if (suppressSms) {
      return {
        'success': true,
        'simulated': true,
        'deliveryMode': 'on_screen',
        'blockedRealSms': true,
        'message': 'SMS OTP suppressed in on-screen testing mode.',
      };
    }
    final formattedPhone = cleanPhone.startsWith('+') ? cleanPhone : '+91$cleanPhone';

    try {
      await client.auth.signInWithOtp(
        phone: formattedPhone,
        shouldCreateUser: true,
      );

      debugPrint('📩 Supabase Auth Phone SMS OTP requested for: $formattedPhone');
      return {'success': true, 'message': 'OTP sent to mobile number $formattedPhone'};
    } on AuthException catch (ae) {
      debugPrint('❌ Supabase Auth Phone OTP Exception [${ae.statusCode}]: ${ae.message}');
      return {'success': false, 'message': ae.message};
    } catch (e) {
      debugPrint('❌ Supabase Auth Phone OTP error: $e');
      return {'success': false, 'message': 'Unable to send SMS OTP. Please try again.'};
    }
  }

  /// Verify Mobile SMS OTP code using Supabase Auth
  Future<Map<String, dynamic>> verifyPhoneOtp({required String phone, required String token}) async {
    final cleanPhone = phone.trim().replaceAll(RegExp(r'[^0-9+]'), '');
    final cleanToken = token.trim();

    if (cleanPhone.isEmpty || cleanToken.isEmpty) {
      return {'success': false, 'message': 'Please enter both mobile number and OTP code.'};
    }
    final formattedPhone = cleanPhone.startsWith('+') ? cleanPhone : '+91$cleanPhone';

    try {
      final AuthResponse response = await client.auth.verifyOTP(
        type: OtpType.sms,
        phone: formattedPhone,
        token: cleanToken,
      );

      if (response.user != null || response.session != null) {
        debugPrint('🎉 Supabase Phone OTP verified successfully for: $formattedPhone');
        return {'success': true, 'message': 'OTP verified successfully.', 'user': response.user};
      }

      return {'success': false, 'message': 'Invalid or expired OTP.'};
    } on AuthException catch (ae) {
      debugPrint('❌ Supabase Verify Phone OTP Exception: ${ae.message}');
      return {'success': false, 'message': 'Invalid or expired OTP.'};
    } catch (e) {
      debugPrint('❌ Supabase Verify Phone OTP Error: $e');
      return {'success': false, 'message': 'Invalid or expired OTP.'};
    }
  }
}

