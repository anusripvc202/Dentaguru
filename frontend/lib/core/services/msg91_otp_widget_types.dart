class Msg91WidgetResult {
  final bool success;
  final String message;
  final String? reqId;
  final String? accessToken;
  final bool isExpired;
  final Map<String, dynamic> raw;

  const Msg91WidgetResult({
    required this.success,
    required this.message,
    this.reqId,
    this.accessToken,
    this.isExpired = false,
    this.raw = const {},
  });
}

class Msg91WidgetMetadata {
  final int? otpLength;
  final int? resendTimerSeconds;
  final bool captchaRequired;

  const Msg91WidgetMetadata({
    this.otpLength,
    this.resendTimerSeconds,
    this.captchaRequired = false,
  });
}

abstract class Msg91WidgetPlatformAdapter {
  Future<bool> initialize(String widgetId, String tokenAuth);
  Future<Msg91WidgetResult> sendOtp(String identifier);
  Future<Msg91WidgetResult> verifyOtp({required String otp, String? reqId});
  Future<Msg91WidgetResult> retryOtp({String? reqId, int? channel});
  Future<Msg91WidgetMetadata> getWidgetMetadata();
}

/// Formats identifier per MSG91 widget specification:
/// mobile numbers carry country code with no leading "+" (e.g. "919876543210");
/// emails are preserved as trimmed lowercase strings.
String formatMsg91Identifier(String raw) {
  final trimmed = raw.trim();
  if (trimmed.contains('@')) return trimmed;
  final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length == 10) return '91$digits';
  if (digits.length == 11 && digits.startsWith('0')) {
    return '91${digits.substring(1)}';
  }
  if (digits.length == 13 && digits.startsWith('910')) {
    return '91${digits.substring(3)}';
  }
  if (digits.length == 14 && digits.startsWith('0091')) {
    return digits.substring(2);
  }
  return digits.isNotEmpty ? digits : trimmed;
}

bool isMsg91ExpiredOtpMessage(String msg) {
  final lower = msg.toLowerCase();
  return lower.contains('expired') ||
      lower.contains('expire') ||
      lower.contains('time out') ||
      lower.contains('timeout') ||
      lower.contains('reqid');
}

String? extractMsg91JwtToken(Map<String, dynamic> raw) {
  for (final candidate in [
    raw['access-token'],
    raw['accessToken'],
    raw['token'],
    raw['message'],
    if (raw['data'] is Map) (raw['data'] as Map)['access-token'],
    if (raw['data'] is Map) (raw['data'] as Map)['accessToken'],
    if (raw['data'] is Map) (raw['data'] as Map)['message'],
  ]) {
    final s = candidate?.toString().trim() ?? '';
    // JWT tokens have three dot-separated segments; avoid misreading plain messages as JWTs
    if (s.isNotEmpty && s.split('.').length == 3) {
      return s;
    }
  }
  final fallback = raw['message']?.toString().trim() ?? '';
  if (fallback.length > 24 && !fallback.contains(' ')) {
    return fallback;
  }
  return null;
}
