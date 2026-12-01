// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

/// Web platform bridge for sharing GS Health.
/// Uses the browser's native Web Share API (`navigator.share`) when available
/// (mobile Chrome/Safari/Edge, supported desktop browsers), returning `false`
/// cleanly when unsupported or cancelled so the caller can fall back gracefully.
Future<bool> invokePlatformNativeShare({
  required String text,
  required String subject,
  String? url,
}) async {
  try {
    final payload = <String, dynamic>{
      'title': subject,
      'text': text,
      if (url != null && url.trim().isNotEmpty) 'url': url.trim(),
    };
    await html.window.navigator.share(payload);
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> invokePlatformTargetedAppShare({
  required String text,
  required String subject,
  required List<String> androidPackages,
}) async {
  // Targeted Android package intents do not exist on web browsers.
  return false;
}

Future<bool> checkPlatformAppInstalled(List<String> androidPackages) async {
  return false;
}
