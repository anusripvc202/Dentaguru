import 'dart:convert';
import 'package:sendotp_flutter_sdk/sendotp_flutter_sdk.dart';
import 'msg91_otp_widget_types.dart';

Msg91WidgetPlatformAdapter createMsg91WidgetAdapter() => _MobileMsg91WidgetAdapter();

class _MobileMsg91WidgetAdapter implements Msg91WidgetPlatformAdapter {
  bool _initialized = false;

  String _extractErrorMessage(Object error, String fallback) {
    final raw = error.toString();
    final jsonStart = raw.indexOf('{');
    if (jsonStart != -1) {
      try {
        final decoded = jsonDecode(raw.substring(jsonStart));
        if (decoded is Map && decoded['message'] != null) {
          final m = decoded['message'].toString().trim();
          if (m.isNotEmpty) return m;
        }
      } catch (_) {}
    }
    return raw.replaceFirst(RegExp(r'^Exception:\s*'), '').trim().isNotEmpty
        ? raw.replaceFirst(RegExp(r'^Exception:\s*'), '').trim()
        : fallback;
  }

  @override
  Future<bool> initialize(String widgetId, String tokenAuth) async {
    if (widgetId.isEmpty || tokenAuth.isEmpty) return false;
    OTPWidget.initializeWidget(widgetId, tokenAuth);
    _initialized = true;
    return true;
  }

  @override
  Future<Msg91WidgetResult> sendOtp(String identifier) async {
    if (!_initialized) {
      return const Msg91WidgetResult(
        success: false,
        message: 'MSG91 OTP widget is not initialized.',
      );
    }
    try {
      final response = await OTPWidget.sendOTP({'identifier': identifier});
      final map = response ?? const <String, dynamic>{};
      final ok = map['type']?.toString().toLowerCase() == 'success';
      final msg = map['message']?.toString().trim() ?? '';
      return Msg91WidgetResult(
        success: ok,
        message: ok ? 'OTP sent successfully.' : (msg.isNotEmpty ? msg : 'Failed to send OTP.'),
        reqId: ok ? (map['request_id']?.toString() ?? map['reqId']?.toString() ?? (msg.isNotEmpty ? msg : null)) : null,
        isExpired: !ok && isMsg91ExpiredOtpMessage(msg),
        raw: map,
      );
    } catch (e) {
      final msg = _extractErrorMessage(e, 'Failed to send OTP.');
      return Msg91WidgetResult(
        success: false,
        message: msg,
        isExpired: isMsg91ExpiredOtpMessage(msg),
      );
    }
  }

  @override
  Future<Msg91WidgetResult> verifyOtp({required String otp, String? reqId}) async {
    if (!_initialized || reqId == null || reqId.trim().isEmpty) {
      return const Msg91WidgetResult(
        success: false,
        message: 'OTP session expired or missing. Please tap Resend code.',
        isExpired: true,
      );
    }
    try {
      final response = await OTPWidget.verifyOTP({
        'reqId': reqId.trim(),
        'otp': otp.trim(),
      });
      final map = response ?? const <String, dynamic>{};
      final ok = map['type']?.toString().toLowerCase() == 'success';
      final msg = map['message']?.toString().trim() ?? '';
      final token = ok ? extractMsg91JwtToken(map) : null;
      return Msg91WidgetResult(
        success: ok && token != null && token.isNotEmpty,
        message: ok ? 'OTP verified.' : (msg.isNotEmpty ? msg : 'Invalid or expired OTP.'),
        accessToken: token,
        isExpired: !ok && isMsg91ExpiredOtpMessage(msg),
        raw: map,
      );
    } catch (e) {
      final msg = _extractErrorMessage(e, 'Invalid or expired OTP.');
      return Msg91WidgetResult(
        success: false,
        message: msg,
        isExpired: isMsg91ExpiredOtpMessage(msg),
      );
    }
  }

  @override
  Future<Msg91WidgetResult> retryOtp({String? reqId, int? channel}) async {
    if (!_initialized || reqId == null || reqId.trim().isEmpty) {
      return const Msg91WidgetResult(
        success: false,
        message: 'OTP session expired. Please request a new OTP.',
        isExpired: true,
      );
    }
    try {
      final payload = <String, dynamic>{
        'reqId': reqId.trim(),
        if (channel != null) 'retryChannel': channel,
      };
      final response = await OTPWidget.retryOTP(payload);
      final map = response ?? const <String, dynamic>{};
      final ok = map['type']?.toString().toLowerCase() == 'success';
      final msg = map['message']?.toString().trim() ?? '';
      return Msg91WidgetResult(
        success: ok,
        message: ok ? 'A new OTP has been sent.' : (msg.isNotEmpty ? msg : 'Failed to resend OTP.'),
        reqId: ok && msg.isNotEmpty ? msg : reqId,
        isExpired: !ok && isMsg91ExpiredOtpMessage(msg),
        raw: map,
      );
    } catch (e) {
      final msg = _extractErrorMessage(e, 'Failed to resend OTP.');
      return Msg91WidgetResult(
        success: false,
        message: msg,
        isExpired: isMsg91ExpiredOtpMessage(msg),
      );
    }
  }

  @override
  Future<Msg91WidgetMetadata> getWidgetMetadata() async {
    if (!_initialized) return const Msg91WidgetMetadata();
    try {
      final res = await OTPWidget.getWidgetProcess();
      final map = res ?? const <String, dynamic>{};
      final data = map['data'] is Map ? Map<String, dynamic>.from(map['data'] as Map) : map;
      final len = int.tryParse((data['otpLength'] ?? data['otp_length'] ?? '').toString());
      final resendSec = int.tryParse((data['resendTimer'] ?? data['otpResendTime'] ?? data['resend_after'] ?? '').toString());
      return Msg91WidgetMetadata(
        otpLength: (len != null && len >= 4 && len <= 9) ? len : null,
        resendTimerSeconds: (resendSec != null && resendSec > 0) ? resendSec : null,
      );
    } catch (_) {
      return const Msg91WidgetMetadata();
    }
  }
}
