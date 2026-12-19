import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../utils/edge_function_router.dart';

class ApiConstants {
  ApiConstants._();

  /// Single authoritative Supabase Project Reference & Endpoints
  static const String edgeSupabaseProjectRef = 'wskeaqayzyyuvuupeiis';
  static const String edgeSupabaseUrl = 'https://$edgeSupabaseProjectRef.supabase.co';
  static const String edgeFunctionsBaseUrl = '$edgeSupabaseUrl/functions/v1';
  static const String edgeApiGatewayUrl = '$edgeFunctionsBaseUrl/api';

  /// Public Supabase Anon/Publishable Key for wskeaqayzyyuvuupeiis (NEVER use service_role in frontend)
  static const String _defaultSupabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Indza2VhcWF5enl5dXZ1dXBlaWlzIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc1NjY0OTEsImV4cCI6MjExMzE0MjQ5MX0.BEPyJLEILDJjXYwRBZbonXkPiW_UF-uWLUZH-GSaIH0';

  /// Deprecated legacy project refs & backend hosts strictly rejected by frontend resolvers
  static const Set<String> _deprecatedSupabaseRefs = {
    'fommrwxpqzkcktweosgp',
    'ojinzcdldwugpnxrnjcq',
  };

  /// Optional compile-time overrides (must still target Supabase; legacy Express/Render URLs are rejected)
  static const String _edgeFunctionsUrl = String.fromEnvironment('EDGE_FUNCTIONS_URL', defaultValue: '');
  static const String _testApiUrl = String.fromEnvironment('TEST_API_URL', defaultValue: '');
  static const String _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: '');
  static const String _envSupabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY', defaultValue: '');
  static const String _testSupabaseUrl = String.fromEnvironment('TEST_SUPABASE_URL', defaultValue: '');
  static const String _testSupabaseAnonKey = String.fromEnvironment('TEST_SUPABASE_ANON_KEY', defaultValue: '');

  /// True when the active backend base URL targets Supabase Edge Functions (`/functions/v1`).
  static bool get isUsingEdgeFunctions => baseUrl.trim().toLowerCase().contains('/functions/v1');

  /// Resolves a full endpoint URL, automatically routing modular `/functions/v1/<path>`
  /// requests to their dedicated Supabase Edge Function.
  static String endpoint(String apiPath) {
    return EdgeFunctionRouter.buildEndpointUri(baseUrl, apiPath).toString();
  }

  /// Compile-time flavor/environment identifier populated by Android `--flavor staging`
  /// OR Web/cross-platform `--dart-define=FLUTTER_APP_FLAVOR=staging` / `--dart-define=APP_ENV=staging`.
  static const String _appFlavor = String.fromEnvironment('FLUTTER_APP_FLAVOR', defaultValue: '');
  static const String _appEnv = String.fromEnvironment('APP_ENV', defaultValue: '');

  /// True when compiled for staging on either Android (`--flavor staging`) or Web (`--dart-define=APP_ENV=staging` / `FLUTTER_APP_FLAVOR=staging`).
  static const bool isStagingFlavorBuild =
      _appFlavor == 'staging' || _appEnv == 'staging';

  /// Staging-only OTP access key supplied via --dart-define=STAGING_OTP_ACCESS_KEY=... for internal QA builds ONLY.
  /// Never hardcoded in source code and never compiled/sent in public production release builds (`kReleaseMode && !isStagingFlavorBuild`).
  static const String _stagingOtpAccessKey = String.fromEnvironment('STAGING_OTP_ACCESS_KEY', defaultValue: '');

  /// Explicit compile-time testing flag for profile / staging builds (false by default).
  static const bool _profileOtpTestDisplayFlag = bool.fromEnvironment('OTP_TEST_DISPLAY', defaultValue: false);

  /// Compile-time testing flag for debug builds (enabled by default in debug; can be turned off via OTP_TEST_DISPLAY=false).
  static const bool _debugOtpTestDisplayFlag = bool.fromEnvironment('OTP_TEST_DISPLAY', defaultValue: true);

  @visibleForTesting
  static bool? debugAllowOnScreenOtpOverride;

  @visibleForTesting
  static String? debugBaseUrlOverride;

  @visibleForTesting
  static String? debugStagingOtpAccessKeyOverride;

  /// On-screen OTP testing display guard:
  /// - Public production release builds (`kReleaseMode && !isStagingFlavorBuild`): NEVER allowed (unconditionally false).
  /// - Dedicated staging flavor builds (`isStagingFlavorBuild`): Permitted ONLY when `OTP_TEST_DISPLAY=true` is explicitly compiled in.
  /// - Profile builds (`kProfileMode`): Disabled by default (`false` unless explicitly opted in).
  /// - Debug builds (`kDebugMode`): Permitted when backend returns `deliveryMode == 'on_screen'`.
  static bool get allowOnScreenOtpDisplay {
    if (isStagingFlavorBuild) {
      if (debugAllowOnScreenOtpOverride != null) return debugAllowOnScreenOtpOverride!;
      return _profileOtpTestDisplayFlag;
    }
    if (kReleaseMode) return false;
    if (debugAllowOnScreenOtpOverride != null) return debugAllowOnScreenOtpOverride!;
    if (kDebugMode) return _debugOtpTestDisplayFlag;
    return _profileOtpTestDisplayFlag;
  }

  /// True ONLY when compile-time on-screen OTP display is enabled AND
  /// the backend explicitly responds with `deliveryMode == 'on_screen'`.
  /// Real SMS/email delivery modes or production release builds always return `false`.
  static bool shouldDisplayOnScreenOtp(Map<String, dynamic>? response) {
    if (!allowOnScreenOtpDisplay || response == null) return false;
    return response['deliveryMode']?.toString().trim() == 'on_screen';
  }

  /// Resolves the staging-only OTP access key header value:
  /// - Public production release builds (`isRelease && !isStagingFlavor`): ALWAYS empty.
  /// - When on-screen OTP display is disabled: ALWAYS empty.
  /// - When targeting Supabase Edge Functions in non-release / staging QA builds: returns STAGING_OTP_ACCESS_KEY if provided.
  static String resolveStagingOtpAccessKey({
    bool isRelease = kReleaseMode,
    bool isStagingFlavor = isStagingFlavorBuild,
    bool? allowOnScreenOtp,
    bool isDebug = kDebugMode,
    bool isWeb = kIsWeb,
    TargetPlatform? platform,
    String testApiUrl = _testApiUrl,
    String localApiUrl = '',
    String? baseUrlOverride,
    String stagingOtpAccessKey = _stagingOtpAccessKey,
  }) {
    if (isRelease && !isStagingFlavor) return '';
    final bool canDisplay = allowOnScreenOtp ?? allowOnScreenOtpDisplay;
    if (!canDisplay) return '';

    final String effectiveUrl = (baseUrlOverride ??
            resolveBaseUrl(
              isRelease: isRelease,
              isStagingFlavor: isStagingFlavor,
              isDebug: isDebug,
              isWeb: isWeb,
              platform: platform,
              testApiUrl: testApiUrl,
              localApiUrl: localApiUrl,
            ))
        .trim()
        .toLowerCase();
    if (!_isValidHttpUrl(effectiveUrl) || isLegacyBackendUrl(effectiveUrl)) {
      return '';
    }
    return stagingOtpAccessKey.trim();
  }

  /// Compile-time staging OTP secret key for authorized QA builds (`''` in public production release builds).
  static String get stagingOtpAccessKey {
    if (kReleaseMode && !isStagingFlavorBuild) return '';
    return resolveStagingOtpAccessKey(
      isRelease: kReleaseMode,
      isStagingFlavor: isStagingFlavorBuild,
      baseUrlOverride: debugBaseUrlOverride,
      stagingOtpAccessKey: debugStagingOtpAccessKeyOverride ?? _stagingOtpAccessKey,
    );
  }

  /// Safely decodes a Supabase JWT payload locally without logging or exposing the token.
  static Map<String, dynamic>? _tryDecodeJwtClaims(String token) {
    final String trimmed = token.trim();
    final List<String> parts = trimmed.split('.');
    if (parts.length != 3 || parts.any((part) => part.isEmpty)) {
      return null;
    }
    try {
      final String normalized = base64Url.normalize(parts[1]);
      final String decoded = utf8.decode(base64Url.decode(normalized));
      final dynamic jsonObj = jsonDecode(decoded);
      if (jsonObj is Map<String, dynamic>) return jsonObj;
      if (jsonObj is Map) return Map<String, dynamic>.from(jsonObj);
    } catch (_) {}
    return null;
  }

  /// Extracts `<ref>` from an exact `https://<ref>.supabase.co` URL, or `null` if invalid/spoofed.
  static String? _extractSupabaseUrlProjectRef(String url) {
    final Uri? parsed = Uri.tryParse(url.trim());
    if (parsed == null) return null;
    if (parsed.scheme.toLowerCase() != 'https') return null;
    if (parsed.hasPort || parsed.userInfo.isNotEmpty) return null;
    final String path = parsed.path;
    if (path.isNotEmpty && path != '/') return null;
    final String host = parsed.host.trim().toLowerCase();
    final RegExpMatch? match = RegExp(r'^([a-z0-9-]+)\.supabase\.co$').firstMatch(host);
    return match?.group(1);
  }

  static bool _isValidHttpUrl(String url) {
    final Uri? parsed = Uri.tryParse(url.trim());
    if (parsed == null) return false;
    final String scheme = parsed.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') && parsed.host.trim().isNotEmpty;
  }

  /// Returns true when a URL points to any decommissioned Express/Render/localhost:5000 backend.
  static bool isLegacyBackendUrl(String url) {
    final String trimmed = url.trim().toLowerCase();
    if (trimmed.isEmpty) return false;
    final Uri? parsed = Uri.tryParse(trimmed);
    final String host = parsed?.host.trim().toLowerCase() ?? '';
    final int port = parsed?.port ?? 0;
    if (host.contains('onrender.com') || host.contains('dentaguru-backend')) {
      return true;
    }
    if ((host == 'localhost' || host == '127.0.0.1' || host == '10.0.2.2') && port == 5000) {
      return true;
    }
    if (trimmed.contains('/api/v1') && !trimmed.contains('.supabase.co/functions/v1')) {
      return true;
    }
    return false;
  }

  /// Returns true if the supplied Supabase URL or anon key points to a deprecated/legacy project ref
  /// or accidentally embeds a privileged `service_role` key.
  static bool isDeprecatedOrPrivilegedSupabaseConfig({
    required String url,
    required String anonKey,
  }) {
    final String normalizedUrl = url.trim().toLowerCase();
    for (final ref in _deprecatedSupabaseRefs) {
      if (normalizedUrl.contains(ref)) return true;
    }
    final Map<String, dynamic>? claims = _tryDecodeJwtClaims(anonKey);
    if (claims != null) {
      final String tokenRef = (claims['ref'] ?? '').toString().trim().toLowerCase();
      final String tokenRole = (claims['role'] ?? '').toString().trim().toLowerCase();
      if (_deprecatedSupabaseRefs.contains(tokenRef)) return true;
      if (tokenRole == 'service_role' || tokenRole == 'supabase_admin') return true;
    }
    return false;
  }

  /// Resolves the Supabase Edge Functions API Base URL across all build modes & platforms.
  /// Always targets Supabase Edge Functions (`https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1`)
  /// and strictly rejects legacy Express/Render or localhost:5000 backend URLs.
  static String resolveBaseUrl({
    bool isRelease = kReleaseMode,
    bool isStagingFlavor = isStagingFlavorBuild,
    bool isDebug = kDebugMode,
    bool isWeb = kIsWeb,
    TargetPlatform? platform,
    String testApiUrl = _testApiUrl,
    String localApiUrl = '',
  }) {
    if (isRelease && !isStagingFlavor) {
      return edgeFunctionsBaseUrl;
    }

    final String cleanEdgeOverride = _edgeFunctionsUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final String cleanTestApiUrl = testApiUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final String cleanLocalApiUrl = localApiUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final String configured = cleanEdgeOverride.isNotEmpty
        ? cleanEdgeOverride
        : (cleanTestApiUrl.isNotEmpty ? cleanTestApiUrl : cleanLocalApiUrl);

    if (configured.isEmpty) {
      return edgeFunctionsBaseUrl;
    }

    if (!_isValidHttpUrl(configured) || isLegacyBackendUrl(configured)) {
      throw StateError(
        'GS HEALTH Backend Configuration Error: Legacy Render/Express or non-Supabase backend URLs '
        'are decommissioned. Configure a valid Supabase Edge Functions URL ($edgeFunctionsBaseUrl) or omit override.',
      );
    }

    final Uri parsed = Uri.parse(configured);
    if (parsed.scheme.toLowerCase() != 'https' ||
        !parsed.host.trim().toLowerCase().endsWith('.supabase.co') ||
        !parsed.path.toLowerCase().contains('/functions/v1')) {
      throw StateError(
        'GS HEALTH Backend Configuration Error: Backend API URL must point to Supabase Edge Functions '
        '($edgeFunctionsBaseUrl).',
      );
    }
    for (final deprecatedRef in _deprecatedSupabaseRefs) {
      if (parsed.host.trim().toLowerCase().startsWith('$deprecatedRef.')) {
        throw StateError(
          'GS HEALTH Backend Configuration Error: Deprecated Supabase project ($deprecatedRef) is disabled; '
          'use $edgeSupabaseProjectRef.',
        );
      }
    }

    return configured;
  }

  /// Returns true when a unit test explicitly points `debugBaseUrlOverride` to loopback.
  static bool get isUsingLocalhostBackend {
    final normalized = baseUrl.trim().toLowerCase();
    return normalized.contains('://localhost:') ||
        normalized.contains('://127.0.0.1:') ||
        normalized.contains('://10.0.2.2:');
  }

  /// Returns true for non-public QA/debug/staging builds.
  static bool isUsingNonProductionBackend({
    bool isRelease = kReleaseMode,
    bool isStagingFlavor = isStagingFlavorBuild,
    bool isDebug = kDebugMode,
    bool isWeb = kIsWeb,
    TargetPlatform? platform,
    String testApiUrl = _testApiUrl,
    String localApiUrl = '',
  }) {
    if (isStagingFlavor) return true;
    return !isRelease;
  }

  /// Resolves the active Supabase project URL & public anon key (`wskeaqayzyyuvuupeiis`).
  /// Defaults directly to `https://wskeaqayzyyuvuupeiis.supabase.co` across all build modes
  /// and strictly rejects `service_role` keys or deprecated project refs.
  static ({String url, String anonKey}) resolveSupabaseConfig({
    bool isRelease = kReleaseMode,
    bool isStagingFlavor = isStagingFlavorBuild,
    bool isDebug = kDebugMode,
    bool isWeb = kIsWeb,
    TargetPlatform? platform,
    String testApiUrl = _testApiUrl,
    String localApiUrl = '',
    String testSupabaseUrl = _testSupabaseUrl,
    String testSupabaseAnonKey = _testSupabaseAnonKey,
  }) {
    if (isRelease && !isStagingFlavor) {
      return (url: edgeSupabaseUrl, anonKey: _defaultSupabaseAnonKey);
    }

    resolveBaseUrl(
      isRelease: isRelease,
      isStagingFlavor: isStagingFlavor,
      isDebug: isDebug,
      isWeb: isWeb,
      platform: platform,
      testApiUrl: testApiUrl,
      localApiUrl: localApiUrl,
    );

    final String effectiveSupaUrl = testSupabaseUrl.trim().isNotEmpty
        ? testSupabaseUrl
        : _envSupabaseUrl;
    final String effectiveSupaKey = testSupabaseAnonKey.trim().isNotEmpty
        ? testSupabaseAnonKey
        : _envSupabaseAnonKey;

    final String cleanUrl = effectiveSupaUrl.trim().isEmpty
        ? edgeSupabaseUrl
        : effectiveSupaUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final String cleanKey = effectiveSupaKey.trim().isEmpty
        ? _defaultSupabaseAnonKey
        : effectiveSupaKey.trim();

    if (!_isValidHttpUrl(cleanUrl)) {
      throw StateError(
        'GS HEALTH Supabase Configuration Error: Supabase URL must be a valid HTTPS URL ($edgeSupabaseUrl).',
      );
    }

    final String? urlRef = _extractSupabaseUrlProjectRef(cleanUrl);
    if (urlRef == null || _deprecatedSupabaseRefs.contains(urlRef)) {
      throw StateError(
        'GS HEALTH Supabase Configuration Error: Invalid or deprecated Supabase URL; expected $edgeSupabaseUrl.',
      );
    }

    if (isDeprecatedOrPrivilegedSupabaseConfig(url: cleanUrl, anonKey: cleanKey)) {
      throw StateError(
        'GS HEALTH Supabase Security Error: Privileged service_role keys or deprecated Supabase project refs '
        'are strictly forbidden in frontend builds.',
      );
    }

    final Map<String, dynamic>? claims = _tryDecodeJwtClaims(cleanKey);
    if (claims != null) {
      final String tokenRef = (claims['ref'] ?? '').toString().trim().toLowerCase();
      final String tokenRole = (claims['role'] ?? '').toString().trim().toLowerCase();
      if (tokenRole != 'anon') {
        throw StateError(
          'GS HEALTH Supabase Security Error: Frontend Supabase key JWT must have role "anon".',
        );
      }
      if (tokenRef.isNotEmpty && tokenRef != urlRef) {
        throw StateError(
          'GS HEALTH Supabase Configuration Error: Mismatched Supabase URL ($urlRef) and key project ref ($tokenRef).',
        );
      }
    }

    return (url: cleanUrl, anonKey: cleanKey);
  }

  /// Supabase Cloud URL (`https://wskeaqayzyyuvuupeiis.supabase.co`)
  static String get supabaseUrl => resolveSupabaseConfig().url;

  /// Supabase Cloud Anon Key (`wskeaqayzyyuvuupeiis` public client key only)
  static String get supabaseAnonKey => resolveSupabaseConfig().anonKey;

  /// Supabase Edge Functions API Base URL (`https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1`)
  static String get baseUrl => debugBaseUrlOverride ?? resolveBaseUrl();

  // Authentication Endpoints
  static String get login => endpoint('/auth/login');
  static String get register => endpoint('/auth/register');
  static String get requestOtp => endpoint('/auth/otp/request');
  static String get verifyOtp => endpoint('/auth/otp/verify');
  static String get realtimeToken => endpoint('/auth/realtime-token');
  static String get fcmToken => endpoint('/auth/fcm-token');
  static String get biometric => endpoint('/auth/biometric');

  // Appointments Endpoints
  static String get appointments => endpoint('/appointments');

  // Clinic Profile Endpoints
  static String get clinics => endpoint('/clinics');

  // Cloud Storage Endpoints (Supabase Storage)
  static String get upload => endpoint('/upload');
  static String get signedUrl => endpoint('/upload/signed-url');

  // Chat Endpoints
  static String get chatSend => endpoint('/chat/send');

  // Medical Records Endpoints
  static String get records => endpoint('/records');

  // Referral & Organic Growth Endpoints
  static String get myReferrals => endpoint('/referrals/my-referrals');
  static String get allReferralsAdmin => endpoint('/referrals/all');
  static String get referralAnalytics => endpoint('/referrals/analytics');
}
