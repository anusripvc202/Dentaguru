import 'package:flutter/foundation.dart';
import 'msg91_otp_widget_types.dart';
import 'msg91_otp_widget_stub.dart'
    if (dart.library.js_interop) 'msg91_otp_widget_web.dart'
    if (dart.library.io) 'msg91_otp_widget_mobile.dart';

export 'msg91_otp_widget_types.dart';

class Msg91OtpWidgetService {
  static final Msg91OtpWidgetService _instance = Msg91OtpWidgetService._internal();
  factory Msg91OtpWidgetService() => _instance;
  Msg91OtpWidgetService._internal();

  /// Public client-side MSG91 widget identifiers (NOT the secret server authkey).
  static const String defaultWidgetId = String.fromEnvironment(
    'MSG91_WIDGET_ID',
    defaultValue: '366c72696333393934303131',
  );
  static const String defaultTokenAuth = String.fromEnvironment(
    'MSG91_WIDGET_TOKEN_AUTH',
    defaultValue: '600054TZUltpcIuN6b24fef8P1',
  );

  /// Retry channel codes from MSG91 playbook: SMS 11, Voice 4, Email 3, WhatsApp 12.
  static const int smsRetryChannel = 11;

  @visibleForTesting
  static Future<Msg91WidgetResult> Function(String identifier)? debugSendOverride;

  @visibleForTesting
  static Future<Msg91WidgetResult> Function({required String otp, String? reqId})?
      debugVerifyOverride;

  @visibleForTesting
  static Future<Msg91WidgetResult> Function({String? reqId, int? channel})?
      debugRetryOverride;

  @visibleForTesting
  static Future<Msg91WidgetMetadata> Function()? debugMetadataOverride;

  final Msg91WidgetPlatformAdapter _adapter = createMsg91WidgetAdapter();
  bool _initialized = false;

  Future<bool> ensureInitialized() async {
    if (_initialized) return true;
    final ok = await _adapter.initialize(defaultWidgetId, defaultTokenAuth);
    _initialized = ok;
    return ok;
  }

  Future<Msg91WidgetResult> sendOtp(String rawIdentifier) async {
    final identifier = formatMsg91Identifier(rawIdentifier);
    if (debugSendOverride != null) {
      return debugSendOverride!(identifier);
    }
    await ensureInitialized();
    return _adapter.sendOtp(identifier);
  }

  Future<Msg91WidgetResult> verifyOtp({required String otp, String? reqId}) async {
    if (debugVerifyOverride != null) {
      return debugVerifyOverride!(otp: otp, reqId: reqId);
    }
    await ensureInitialized();
    return _adapter.verifyOtp(otp: otp.trim(), reqId: reqId);
  }

  Future<Msg91WidgetResult> retryOtp({String? reqId, int? channel}) async {
    if (debugRetryOverride != null) {
      return debugRetryOverride!(reqId: reqId, channel: channel);
    }
    await ensureInitialized();
    return _adapter.retryOtp(
      reqId: reqId,
      channel: kIsWeb ? null : (channel ?? smsRetryChannel),
    );
  }

  Future<Msg91WidgetMetadata> getWidgetMetadata() async {
    if (debugMetadataOverride != null) {
      return debugMetadataOverride!();
    }
    await ensureInitialized();
    return _adapter.getWidgetMetadata();
  }
}
