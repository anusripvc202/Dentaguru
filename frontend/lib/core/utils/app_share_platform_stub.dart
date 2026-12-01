import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Mobile / Desktop native platform bridge for sharing GS Health.
/// On Android, delegates to `MainActivity` via `com.example.dentaguru/app_share`
/// for native `Intent.ACTION_SEND` chooser and targeted package delivery.
const MethodChannel _appShareChannel = MethodChannel('com.example.dentaguru/app_share');

Future<bool> invokePlatformNativeShare({
  required String text,
  required String subject,
  String? url,
}) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  try {
    final ok = await _appShareChannel.invokeMethod<bool>('shareText', <String, dynamic>{
      'text': text,
      'subject': subject,
    });
    return ok == true;
  } catch (_) {
    return false;
  }
}

Future<bool> invokePlatformTargetedAppShare({
  required String text,
  required String subject,
  required List<String> androidPackages,
}) async {
  if (defaultTargetPlatform != TargetPlatform.android || androidPackages.isEmpty) {
    return false;
  }
  try {
    final ok = await _appShareChannel.invokeMethod<bool>('shareTextToPackage', <String, dynamic>{
      'text': text,
      'subject': subject,
      'packages': androidPackages,
    });
    return ok == true;
  } catch (_) {
    return false;
  }
}

Future<bool> checkPlatformAppInstalled(List<String> androidPackages) async {
  if (defaultTargetPlatform != TargetPlatform.android || androidPackages.isEmpty) {
    return false;
  }
  try {
    final installed = await _appShareChannel.invokeMethod<bool>('isAnyPackageInstalled', <String, dynamic>{
      'packages': androidPackages,
    });
    return installed == true;
  } catch (_) {
    return false;
  }
}
