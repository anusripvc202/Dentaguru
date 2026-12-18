import 'dart:convert';
import 'dart:js_interop';
import 'msg91_otp_widget_types.dart';

@JS('__gsMsg91.ensureInitialized')
external JSPromise<JSString> _jsEnsureInitialized(JSString widgetId, JSString tokenAuth);

@JS('__gsMsg91.sendOtp')
external JSPromise<JSString> _jsSendOtp(JSString identifier);

@JS('__gsMsg91.verifyOtp')
external JSPromise<JSString> _jsVerifyOtp(JSString otp, JSString reqId);

@JS('__gsMsg91.retryOtp')
external JSPromise<JSString> _jsRetryOtp(JSString channel, JSString reqId);

@JS('__gsMsg91.getWidgetData')
external JSString _jsGetWidgetData();

Msg91WidgetPlatformAdapter createMsg91WidgetAdapter() => _WebMsg91WidgetAdapter();

class _WebMsg91WidgetAdapter implements Msg91WidgetPlatformAdapter {
  bool _initialized = false;
  String _widgetId = '';
  String _tokenAuth = '';

  Map<String, dynamic> _decodeJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return {'type': 'error', 'message': raw};
  }

  @override
  Future<bool> initialize(String widgetId, String tokenAuth) async {
    _widgetId = widgetId;
    _tokenAuth = tokenAuth;
    if (widgetId.isEmpty || tokenAuth.isEmpty) return false;
    try {
      await _jsEnsureInitialized(widgetId.toJS, tokenAuth.toJS).toDart;
      _initialized = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _ensureReady() async {
    if (_initialized) return true;
    if (_widgetId.isEmpty || _tokenAuth.isEmpty) return false;
    return initialize(_widgetId, _tokenAuth);
  }

  @override
  Future<Msg91WidgetResult> sendOtp(String identifier) async {
    if (!await _ensureReady()) {
      return const Msg91WidgetResult(
        success: false,
        message: 'Unable to load MSG91 OTP widget. Check your internet connection and retry.',
      );
    }
    try {
      final rawStr = (await _jsSendOtp(identifier.toJS).toDart).toDart;
      final parsed = _decodeJson(rawStr);
      final ok = parsed['type']?.toString().toLowerCase() == 'success';
      final msg = parsed['message']?.toString() ?? '';
      return Msg91WidgetResult(
        success: ok,
        message: ok ? 'OTP sent successfully.' : (msg.isNotEmpty ? msg : 'Failed to send OTP.'),
        reqId: ok ? (parsed['request_id']?.toString() ?? parsed['reqId']?.toString() ?? (msg.isNotEmpty ? msg : null)) : null,
        isExpired: !ok && isMsg91ExpiredOtpMessage(msg),
        raw: parsed,
      );
    } catch (e) {
      return Msg91WidgetResult(
        success: false,
        message: 'Failed to send OTP: $e',
      );
    }
  }

  @override
  Future<Msg91WidgetResult> verifyOtp({required String otp, String? reqId}) async {
    if (!await _ensureReady()) {
      return const Msg91WidgetResult(
        success: false,
        message: 'MSG91 OTP widget is not initialized. Please request a new OTP.',
      );
    }
    try {
      final rawStr = (await _jsVerifyOtp(otp.toJS, (reqId ?? '').toJS).toDart).toDart;
      final parsed = _decodeJson(rawStr);
      final ok = parsed['type']?.toString().toLowerCase() == 'success';
      final msg = parsed['message']?.toString() ?? '';
      final token = ok ? extractMsg91JwtToken(parsed) : null;
      return Msg91WidgetResult(
        success: ok && token != null && token.isNotEmpty,
        message: ok ? 'OTP verified.' : (msg.isNotEmpty ? msg : 'Invalid or expired OTP.'),
        accessToken: token,
        isExpired: !ok && isMsg91ExpiredOtpMessage(msg),
        raw: parsed,
      );
    } catch (e) {
      final errStr = e.toString();
      return Msg91WidgetResult(
        success: false,
        message: errStr,
        isExpired: isMsg91ExpiredOtpMessage(errStr),
      );
    }
  }

  @override
  Future<Msg91WidgetResult> retryOtp({String? reqId, int? channel}) async {
    if (!await _ensureReady()) {
      return const Msg91WidgetResult(
        success: false,
        message: 'MSG91 OTP widget is not ready. Please try again.',
      );
    }
    try {
      final ch = channel == null ? '' : channel.toString();
      final rawStr = (await _jsRetryOtp(ch.toJS, (reqId ?? '').toJS).toDart).toDart;
      final parsed = _decodeJson(rawStr);
      final ok = parsed['type']?.toString().toLowerCase() == 'success';
      final msg = parsed['message']?.toString() ?? '';
      return Msg91WidgetResult(
        success: ok,
        message: ok ? 'A new OTP has been sent.' : (msg.isNotEmpty ? msg : 'Unable to resend OTP.'),
        reqId: ok && msg.isNotEmpty ? msg : reqId,
        isExpired: !ok && isMsg91ExpiredOtpMessage(msg),
        raw: parsed,
      );
    } catch (e) {
      return Msg91WidgetResult(
        success: false,
        message: 'Unable to resend OTP: $e',
      );
    }
  }

  @override
  Future<Msg91WidgetMetadata> getWidgetMetadata() async {
    try {
      await _ensureReady();
      final rawStr = _jsGetWidgetData().toDart;
      final parsed = _decodeJson(rawStr);
      final len = int.tryParse((parsed['otpLength'] ?? parsed['otp_length'] ?? '').toString());
      final resendSec = int.tryParse((parsed['resendTimer'] ?? parsed['otpResendTime'] ?? parsed['resend_after'] ?? '').toString());
      final captcha = parsed['captcha'] == true || parsed['isCaptcha'] == true;
      return Msg91WidgetMetadata(
        otpLength: (len != null && len >= 4 && len <= 9) ? len : null,
        resendTimerSeconds: (resendSec != null && resendSec > 0) ? resendSec : null,
        captchaRequired: captcha,
      );
    } catch (_) {
      return const Msg91WidgetMetadata();
    }
  }
}
