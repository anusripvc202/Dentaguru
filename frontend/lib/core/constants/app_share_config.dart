import 'package:flutter/foundation.dart';

/// Verified configuration and promotional copy for sharing the GS Health App.
///
/// Safety guarantees:
/// - Never invents or hardcodes fake/placeholder app store download URLs.
/// - Official Google Play Store and iOS App Store links must be supplied via
///   build-time `--dart-define=PLAY_STORE_URL=...` and `--dart-define=APP_STORE_URL=...`.
/// - Includes the iOS App Store link ONLY when a verified App Store URL is configured.
/// - Never embeds any patient personal information in shared messages.
class AppShareConfig {
  AppShareConfig._();

  static const String appName = 'GS Health';

  /// Friendly promotional message introducing GS Health (contains zero patient PII).
  static const String promotionalMessage =
      'Discover GS Health – Your healthcare companion! Connect with doctors, '
      'book consultations, manage prescriptions and keep your health records '
      'in one place. Download GS Health and explore smarter healthcare.';

  /// Professional promotional message for Doctor Dashboard Share App (contains zero doctor/patient PII).
  static const String doctorPromotionalMessage =
      'Discover GS Health! Connect with healthcare professionals, manage '
      'appointments, and access convenient healthcare services. '
      'Download the GS Health app today.';

  /// Professional promotional message for Clinic Profile Share App (contains zero clinic/patient PII).
  static const String clinicPromotionalMessage =
      'Discover GS Health! Connect with healthcare professionals, manage '
      'clinic services, and access convenient healthcare features. '
      'Download the GS Health app today.';

  /// Configured official Google Play Store URL via `--dart-define=PLAY_STORE_URL=...`.
  static const String _configuredPlayStoreUrl =
      String.fromEnvironment('PLAY_STORE_URL', defaultValue: '');

  /// Configured official iOS App Store URL via `--dart-define=APP_STORE_URL=...`.
  /// Left empty unless GS Health is officially published on the Apple App Store.
  static const String _configuredAppStoreUrl =
      String.fromEnvironment('APP_STORE_URL', defaultValue: '');

  /// Optional verified official web portal URL via `--dart-define=APP_WEB_URL=...`.
  static const String _configuredWebUrl =
      String.fromEnvironment('APP_WEB_URL', defaultValue: '');

  @visibleForTesting
  static String? debugPlayStoreUrlOverride;

  @visibleForTesting
  static String? debugAppStoreUrlOverride;

  @visibleForTesting
  static String? debugWebUrlOverride;

  @visibleForTesting
  static void resetTestOverrides() {
    debugPlayStoreUrlOverride = null;
    debugAppStoreUrlOverride = null;
    debugWebUrlOverride = null;
  }

  /// Validates that [rawUrl] is a genuine, verified Google Play Store app link
  /// (rejects empty strings, non-HTTPS links, and placeholder `com.example.*` IDs).
  static bool isVerifiedPlayStoreUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    if (uri.host.toLowerCase() != 'play.google.com') return false;
    if (uri.path != '/store/apps/details') return false;
    final appId = (uri.queryParameters['id'] ?? '').trim();
    if (appId.isEmpty || !appId.contains('.')) return false;
    final lowerId = appId.toLowerCase();
    if (lowerId.startsWith('com.example.') ||
        lowerId.contains('placeholder') ||
        lowerId.contains('dummy') ||
        lowerId.contains('fake') ||
        lowerId.contains('your.')) {
      return false;
    }
    return true;
  }

  /// Validates that [rawUrl] is a genuine, verified Apple App Store link.
  static bool isVerifiedAppStoreUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host != 'apps.apple.com' && host != 'itunes.apple.com') return false;
    final lowerPath = uri.path.toLowerCase();
    if (!lowerPath.contains('/app/') ||
        lowerPath.contains('placeholder') ||
        lowerPath.contains('fake') ||
        lowerPath.contains('id000000')) {
      return false;
    }
    return true;
  }

  /// Validates an optional official HTTPS web URL (never localhost/placeholder).
  static bool isVerifiedWebUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty ||
        host == 'localhost' ||
        host.startsWith('127.') ||
        host.contains('example.com') ||
        host.contains('placeholder')) {
      return false;
    }
    return true;
  }

  /// Returns the verified Google Play Store URL if configured, otherwise `''`.
  static String get playStoreUrl {
    final candidate = debugPlayStoreUrlOverride ?? _configuredPlayStoreUrl;
    return isVerifiedPlayStoreUrl(candidate) ? candidate.trim() : '';
  }

  /// Returns the verified iOS App Store URL ONLY if configured and available, otherwise `''`.
  static String get appStoreUrl {
    final candidate = debugAppStoreUrlOverride ?? _configuredAppStoreUrl;
    return isVerifiedAppStoreUrl(candidate) ? candidate.trim() : '';
  }

  /// Returns an optional verified web URL if configured, otherwise `''`.
  static String get officialWebUrl {
    final candidate = debugWebUrlOverride ?? _configuredWebUrl;
    return isVerifiedWebUrl(candidate) ? candidate.trim() : '';
  }

  /// Returns the primary verified share link (Google Play Store first, then iOS App Store,
  /// then official web URL if configured; empty string when no official link is configured yet).
  static String get primaryDownloadUrl {
    if (playStoreUrl.isNotEmpty) return playStoreUrl;
    if (appStoreUrl.isNotEmpty) return appStoreUrl;
    if (officialWebUrl.isNotEmpty) return officialWebUrl;
    return '';
  }

  /// True when at least one verified official store or app download link is configured.
  static bool get hasVerifiedDownloadLink => primaryDownloadUrl.isNotEmpty;

  /// Builds the full share text containing the promotional message plus
  /// verified official store links (never includes personal data or invented links).
  static String buildShareText({String? promotionalMessageOverride}) {
    final baseMessage = (promotionalMessageOverride != null &&
            promotionalMessageOverride.trim().isNotEmpty)
        ? promotionalMessageOverride.trim()
        : promotionalMessage;
    final buffer = StringBuffer(baseMessage);
    final play = playStoreUrl;
    final ios = appStoreUrl;
    final web = officialWebUrl;

    if (play.isNotEmpty || ios.isNotEmpty || web.isNotEmpty) {
      buffer.writeln();
      if (play.isNotEmpty) {
        buffer.write('\nGoogle Play: $play');
      }
      if (ios.isNotEmpty) {
        buffer.write('\nApp Store: $ios');
      }
      if (play.isEmpty && ios.isEmpty && web.isNotEmpty) {
        buffer.write('\nOfficial Website: $web');
      }
    }

    return buffer.toString();
  }
}
