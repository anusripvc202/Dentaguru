import 'msg91_otp_widget_types.dart';

Msg91WidgetPlatformAdapter createMsg91WidgetAdapter() => _StubMsg91WidgetAdapter();

class _StubMsg91WidgetAdapter implements Msg91WidgetPlatformAdapter {
  @override
  Future<bool> initialize(String widgetId, String tokenAuth) async => false;

  @override
  Future<Msg91WidgetResult> sendOtp(String identifier) async =>
      const Msg91WidgetResult(
        success: false,
        message: 'MSG91 OTP widget is unavailable on this platform.',
      );

  @override
  Future<Msg91WidgetResult> verifyOtp({required String otp, String? reqId}) async =>
      const Msg91WidgetResult(
        success: false,
        message: 'MSG91 OTP widget is unavailable on this platform.',
      );

  @override
  Future<Msg91WidgetResult> retryOtp({String? reqId, int? channel}) async =>
      const Msg91WidgetResult(
        success: false,
        message: 'MSG91 OTP widget is unavailable on this platform.',
      );

  @override
  Future<Msg91WidgetMetadata> getWidgetMetadata() async =>
      const Msg91WidgetMetadata();
}
