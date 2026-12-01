import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_share_config.dart';
import '../utils/app_share_platform_stub.dart'
    if (dart.library.html) '../utils/app_share_platform_web.dart' as platform_share;

enum ShareSocialChannel {
  whatsapp,
  instagram,
  facebook,
}

enum AppShareOutcomeStatus {
  /// The social app or web share composer was successfully opened for the user to send/post.
  launchedApp,

  /// The OS / browser native share sheet was successfully opened.
  openedNativeShareSheet,

  /// The verified link or share message was copied to the clipboard.
  copiedToClipboard,

  /// The target app is not installed / unavailable and user should use fallback (Copy Link or Native Share).
  unavailableNeedsFallback,

  /// An unexpected error occurred.
  failed,
}

class AppShareResult {
  final AppShareOutcomeStatus status;
  final String message;
  final bool appNotInstalled;
  final bool copiedToClipboard;

  const AppShareResult({
    required this.status,
    required this.message,
    this.appNotInstalled = false,
    this.copiedToClipboard = false,
  });

  bool get isSuccess =>
      status == AppShareOutcomeStatus.launchedApp ||
      status == AppShareOutcomeStatus.openedNativeShareSheet ||
      status == AppShareOutcomeStatus.copiedToClipboard;
}

/// Cross-platform Share GS Health App service supporting Android APK, Flutter Web,
/// and Desktop browsers with honest feedback and Copy Link / Native Share fallbacks.
class AppShareService {
  AppShareService._();

  static const List<String> whatsappAndroidPackages = [
    'com.whatsapp',
    'com.whatsapp.w4b',
  ];

  static const List<String> instagramAndroidPackages = [
    'com.instagram.android',
  ];

  static const List<String> facebookAndroidPackages = [
    'com.facebook.katana',
    'com.facebook.lite',
    'com.facebook.orca',
  ];

  @visibleForTesting
  static Future<bool> Function(Uri uri, LaunchMode mode)? debugLaunchUrlOverride;

  @visibleForTesting
  static Future<bool> Function(Uri uri)? debugCanLaunchUrlOverride;

  @visibleForTesting
  static Future<bool> Function({
    required String text,
    required String subject,
    String? url,
  })? debugNativeShareOverride;

  @visibleForTesting
  static Future<bool> Function({
    required String text,
    required String subject,
    required List<String> androidPackages,
  })? debugTargetedAppShareOverride;

  @visibleForTesting
  static Future<bool> Function(List<String> androidPackages)? debugAppInstalledOverride;

  @visibleForTesting
  static Future<void> Function(String text)? debugClipboardWriteOverride;

  @visibleForTesting
  static bool? debugIsWebOverride;

  @visibleForTesting
  static TargetPlatform? debugTargetPlatformOverride;

  static bool get _isWeb => debugIsWebOverride ?? kIsWeb;
  static TargetPlatform get _platform => debugTargetPlatformOverride ?? defaultTargetPlatform;

  @visibleForTesting
  static void resetTestOverrides() {
    debugLaunchUrlOverride = null;
    debugCanLaunchUrlOverride = null;
    debugNativeShareOverride = null;
    debugTargetedAppShareOverride = null;
    debugAppInstalledOverride = null;
    debugClipboardWriteOverride = null;
    debugIsWebOverride = null;
    debugTargetPlatformOverride = null;
  }

  /// Builds the WhatsApp native deep link (`whatsapp://send?text=...`).
  static Uri buildWhatsAppDeepLink(String shareText) {
    return Uri(
      scheme: 'whatsapp',
      host: 'send',
      queryParameters: <String, String>{'text': shareText},
    );
  }

  /// Builds the cross-platform WhatsApp web share link (`https://wa.me/?text=...`).
  static Uri buildWhatsAppWebUri(String shareText) {
    return Uri.https('wa.me', '/', <String, String>{'text': shareText});
  }

  /// Builds the Facebook web sharer URI when a verified official link is available.
  static Uri? buildFacebookSharerUri({
    required String shareText,
    required String shareUrl,
  }) {
    final trimmedUrl = shareUrl.trim();
    if (trimmedUrl.isEmpty) return null;
    return Uri.https('www.facebook.com', '/sharer/sharer.php', <String, String>{
      'u': trimmedUrl,
      'quote': shareText,
    });
  }

  static Future<bool> _canLaunch(Uri uri) async {
    if (debugCanLaunchUrlOverride != null) {
      return debugCanLaunchUrlOverride!(uri);
    }
    try {
      return await canLaunchUrl(uri);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _launch(Uri uri, {LaunchMode mode = LaunchMode.externalApplication}) async {
    if (debugLaunchUrlOverride != null) {
      return debugLaunchUrlOverride!(uri, mode);
    }
    try {
      return await launchUrl(uri, mode: mode);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _nativeShare({
    required String text,
    required String subject,
    String? url,
  }) async {
    if (debugNativeShareOverride != null) {
      return debugNativeShareOverride!(text: text, subject: subject, url: url);
    }
    return platform_share.invokePlatformNativeShare(
      text: text,
      subject: subject,
      url: url,
    );
  }

  static Future<bool> _targetedShare({
    required String text,
    required String subject,
    required List<String> androidPackages,
  }) async {
    if (debugTargetedAppShareOverride != null) {
      return debugTargetedAppShareOverride!(
        text: text,
        subject: subject,
        androidPackages: androidPackages,
      );
    }
    return platform_share.invokePlatformTargetedAppShare(
      text: text,
      subject: subject,
      androidPackages: androidPackages,
    );
  }

  static Future<bool> _isAppInstalled(List<String> androidPackages) async {
    if (debugAppInstalledOverride != null) {
      return debugAppInstalledOverride!(androidPackages);
    }
    return platform_share.checkPlatformAppInstalled(androidPackages);
  }

  static Future<bool> _writeClipboard(String value) async {
    try {
      if (debugClipboardWriteOverride != null) {
        await debugClipboardWriteOverride!(value);
      } else {
        await Clipboard.setData(ClipboardData(text: value));
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Copies the official app link (if verified & configured) or the full promotional share text.
  static Future<AppShareResult> copyShareLinkOrMessage({
    bool includeMessage = false,
    String? promotionalMessageOverride,
  }) async {
    final primaryUrl = AppShareConfig.primaryDownloadUrl;
    final String toCopy = includeMessage || primaryUrl.isEmpty
        ? AppShareConfig.buildShareText(
            promotionalMessageOverride: promotionalMessageOverride,
          )
        : primaryUrl;

    final copied = await _writeClipboard(toCopy);
    if (!copied) {
      return const AppShareResult(
        status: AppShareOutcomeStatus.failed,
        message: 'Could not copy to clipboard. Please try again.',
      );
    }

    final label = (!includeMessage && primaryUrl.isNotEmpty)
        ? 'Official GS Health app link copied to clipboard.'
        : 'GS Health share message copied to clipboard.';
    return AppShareResult(
      status: AppShareOutcomeStatus.copiedToClipboard,
      message: label,
      copiedToClipboard: true,
    );
  }

  /// Opens the platform's native share sheet (Android `ACTION_SEND` chooser or browser Web Share API).
  static Future<AppShareResult> openNativeShareSheet({
    String? promotionalMessageOverride,
  }) async {
    final shareText = AppShareConfig.buildShareText(
      promotionalMessageOverride: promotionalMessageOverride,
    );
    final primaryUrl = AppShareConfig.primaryDownloadUrl;

    final opened = await _nativeShare(
      text: shareText,
      subject: 'Download ${AppShareConfig.appName}',
      url: primaryUrl.isNotEmpty ? primaryUrl : null,
    );

    if (opened) {
      return const AppShareResult(
        status: AppShareOutcomeStatus.openedNativeShareSheet,
        message: 'Share sheet opened. Choose an app to share GS Health.',
      );
    }

    return const AppShareResult(
      status: AppShareOutcomeStatus.unavailableNeedsFallback,
      message: 'Native share sheet is not available on this device. Use Copy Link below.',
    );
  }

  /// 1. WhatsApp Sharing
  /// - Android: Tries native `whatsapp://send?text=...`, then targeted `ACTION_SEND` to WhatsApp,
  ///   then `https://wa.me/?text=...` fallback.
  /// - Web/Desktop: Opens `https://wa.me/?text=...`.
  /// - Missing app / launch failure: Returns `unavailableNeedsFallback` so the UI offers Copy Link / Native Share.
  static Future<AppShareResult> shareViaWhatsApp({
    String? promotionalMessageOverride,
  }) async {
    final shareText = AppShareConfig.buildShareText(
      promotionalMessageOverride: promotionalMessageOverride,
    );
    final webUri = buildWhatsAppWebUri(shareText);

    if (!_isWeb) {
      final deepLink = buildWhatsAppDeepLink(shareText);
      if (await _canLaunch(deepLink)) {
        final launched = await _launch(deepLink, mode: LaunchMode.externalApplication);
        if (launched) {
          return const AppShareResult(
            status: AppShareOutcomeStatus.launchedApp,
            message: 'WhatsApp opened. Select a contact or group to share GS Health.',
          );
        }
      }

      if (_platform == TargetPlatform.android) {
        final targeted = await _targetedShare(
          text: shareText,
          subject: 'Download ${AppShareConfig.appName}',
          androidPackages: whatsappAndroidPackages,
        );
        if (targeted) {
          return const AppShareResult(
            status: AppShareOutcomeStatus.launchedApp,
            message: 'WhatsApp opened. Select a contact or group to share GS Health.',
          );
        }
      }
    }

    // Web / Desktop or mobile fallback via https://wa.me/
    if (await _canLaunch(webUri)) {
      final launched = await _launch(
        webUri,
        mode: _isWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
      );
      if (launched) {
        return const AppShareResult(
          status: AppShareOutcomeStatus.launchedApp,
          message: 'WhatsApp Web opened. Select a contact or group to share GS Health.',
        );
      }
    }

    return const AppShareResult(
      status: AppShareOutcomeStatus.unavailableNeedsFallback,
      appNotInstalled: true,
      message: 'WhatsApp is not available on this device. You can copy the message or use Share Sheet.',
    );
  }

  /// 2. Instagram Sharing
  /// Instagram does not support pre-filling external links via URL scheme, so we:
  /// - Copy the ready promotional message (+ official link when configured) to clipboard.
  /// - Attempt to open Instagram (or native share sheet if requested).
  /// - NEVER claim the message or link was automatically shared.
  static Future<AppShareResult> copyAndOpenInstagram({
    String? promotionalMessageOverride,
  }) async {
    final shareText = AppShareConfig.buildShareText(
      promotionalMessageOverride: promotionalMessageOverride,
    );
    final copied = await _writeClipboard(shareText);

    if (!_isWeb) {
      final instaUri = Uri.parse('instagram://app');
      final isInstalled = _platform == TargetPlatform.android
          ? await _isAppInstalled(instagramAndroidPackages)
          : await _canLaunch(instaUri);

      if (isInstalled || await _canLaunch(instaUri)) {
        final launched = await _launch(instaUri, mode: LaunchMode.externalApplication);
        if (launched) {
          return AppShareResult(
            status: AppShareOutcomeStatus.launchedApp,
            copiedToClipboard: copied,
            message: copied
                ? 'Message copied and Instagram opened. Paste it in your Story, Bio, or Direct Message to share.'
                : 'Instagram opened. Paste the promotional message to share GS Health.',
          );
        }
      }

      return AppShareResult(
        status: copied
            ? AppShareOutcomeStatus.copiedToClipboard
            : AppShareOutcomeStatus.unavailableNeedsFallback,
        appNotInstalled: true,
        copiedToClipboard: copied,
        message: copied
            ? 'Instagram is not installed. The GS Health message has been copied so you can paste or share it.'
            : 'Instagram is not installed on this device. Use Copy Link or Share Sheet instead.',
      );
    }

    // Web / Desktop browser
    final webInsta = Uri.parse('https://www.instagram.com/');
    final launchedWeb = await _canLaunch(webInsta) &&
        await _launch(webInsta, mode: LaunchMode.platformDefault);
    if (launchedWeb) {
      return AppShareResult(
        status: AppShareOutcomeStatus.launchedApp,
        copiedToClipboard: copied,
        message: copied
            ? 'Message copied and Instagram opened in a new tab. Paste it to share GS Health.'
            : 'Instagram opened in a new tab. Copy the message to share GS Health.',
      );
    }

    return AppShareResult(
      status: copied
          ? AppShareOutcomeStatus.copiedToClipboard
          : AppShareOutcomeStatus.unavailableNeedsFallback,
      appNotInstalled: true,
      copiedToClipboard: copied,
      message: copied
          ? 'Could not open Instagram directly. The GS Health share message has been copied to your clipboard.'
          : 'Could not open Instagram directly. Please use Copy Link instead.',
    );
  }

  /// 3. Facebook Sharing
  /// - Uses Facebook's official sharer URL when a verified official link is configured.
  /// - On Android, falls back to targeted native Facebook `ACTION_SEND` if installed.
  /// - When Facebook is unavailable or no verified public URL is configured yet,
  ///   returns `unavailableNeedsFallback` so the UI presents Copy Link / Native Share cleanly.
  static Future<AppShareResult> shareViaFacebook({
    String? promotionalMessageOverride,
  }) async {
    final shareText = AppShareConfig.buildShareText(
      promotionalMessageOverride: promotionalMessageOverride,
    );
    final primaryUrl = AppShareConfig.primaryDownloadUrl;
    final sharerUri = buildFacebookSharerUri(
      shareText: shareText,
      shareUrl: primaryUrl,
    );

    if (sharerUri != null && await _canLaunch(sharerUri)) {
      final launched = await _launch(
        sharerUri,
        mode: _isWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
      );
      if (launched) {
        return const AppShareResult(
          status: AppShareOutcomeStatus.launchedApp,
          message: 'Facebook share composer opened. Review and post to share GS Health.',
        );
      }
    }

    // On Android, try targeted Facebook app share intent
    if (!_isWeb && _platform == TargetPlatform.android) {
      final targeted = await _targetedShare(
        text: shareText,
        subject: 'Download ${AppShareConfig.appName}',
        androidPackages: facebookAndroidPackages,
      );
      if (targeted) {
        return const AppShareResult(
          status: AppShareOutcomeStatus.launchedApp,
          message: 'Facebook opened. Review and post to share GS Health.',
        );
      }
    }

    return const AppShareResult(
      status: AppShareOutcomeStatus.unavailableNeedsFallback,
      appNotInstalled: true,
      message: 'Facebook sharing is unavailable right now. You can copy the GS Health link or use Share Sheet.',
    );
  }
}
