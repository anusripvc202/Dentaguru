import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

const MethodChannel _recordFilesChannel =
    MethodChannel('com.example.dentaguru/record_files');

Future<Map<String, dynamic>?> pickPlatformRecordFile() async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      final dynamic result =
          await _recordFilesChannel.invokeMethod<dynamic>('pickRecordFile');
      if (result == null) return null;
      if (result is Map) {
        final rawBytes = result['bytes'];
        final Uint8List bytes = rawBytes is Uint8List
            ? rawBytes
            : (rawBytes is List<int>
                ? Uint8List.fromList(rawBytes)
                : Uint8List(0));
        if (bytes.isEmpty) return null;
        return {
          'name': (result['name'] ?? '').toString(),
          'mimeType': (result['mimeType'] ?? '').toString(),
          'bytes': bytes,
          'sizeBytes': result['sizeBytes'] is int
              ? result['sizeBytes'] as int
              : bytes.length,
        };
      }
      return null;
    } on MissingPluginException {
      // Fallback for test or non-Android runtimes without native channel handler
    }
  }

  final picker = ImagePicker();
  final XFile? picked = await picker.pickMedia();
  if (picked == null) return null;
  final Uint8List bytes = await picked.readAsBytes();
  return {
    'name': picked.name,
    'mimeType': picked.mimeType ?? '',
    'bytes': bytes,
    'sizeBytes': bytes.length,
  };
}

Future<List<Map<String, dynamic>>> pickPlatformMultipleRecordFiles() async {
  // On Android native channel, pickRecordFile supports PDFs + images reliably.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    final single = await pickPlatformRecordFile();
    return single == null ? const [] : [single];
  }
  try {
    final picker = ImagePicker();
    final List<XFile> pickedList = await picker.pickMultiImage(imageQuality: 90, maxWidth: 2048);
    if (pickedList.isEmpty) return const [];
    final out = <Map<String, dynamic>>[];
    for (final picked in pickedList) {
      final bytes = await picked.readAsBytes();
      if (bytes.isNotEmpty) {
        out.add({
          'name': picked.name,
          'mimeType': picked.mimeType ?? 'image/jpeg',
          'bytes': bytes,
          'sizeBytes': bytes.length,
        });
      }
    }
    return out;
  } catch (_) {
    final single = await pickPlatformRecordFile();
    return single == null ? const [] : [single];
  }
}

Future<Map<String, dynamic>?> capturePlatformCameraPhoto({
  bool useFrontCamera = false,
}) async {
  try {
    final picker = ImagePicker();
    final XFile? captured = await picker.pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: useFrontCamera ? CameraDevice.front : CameraDevice.rear,
      imageQuality: 88,
      maxWidth: 2048,
    );
    if (captured == null) {
      return {'cancelled': true};
    }
    final Uint8List bytes = await captured.readAsBytes();
    final String safeName = captured.name.trim().isNotEmpty
        ? captured.name.trim()
        : 'camera_scan_${DateTime.now().millisecondsSinceEpoch}.jpg';
    return {
      'name': safeName,
      'mimeType': captured.mimeType ?? 'image/jpeg',
      'bytes': bytes,
      'sizeBytes': bytes.length,
    };
  } on PlatformException catch (e) {
    final codeLower = e.code.toLowerCase();
    final msgLower = (e.message ?? '').toLowerCase();
    final isDenied = codeLower.contains('denied') ||
        codeLower.contains('permission') ||
        msgLower.contains('permission') ||
        msgLower.contains('denied');
    return {
      'permissionDenied': isDenied,
      'error': isDenied
          ? 'Camera permission was denied. Please enable Camera permission in device settings or use Upload from Gallery / Files.'
          : (e.message?.trim().isNotEmpty == true
              ? e.message!.trim()
              : 'Unable to open camera. Please try again or upload a file.'),
    };
  } catch (e) {
    return {
      'permissionDenied': false,
      'error': 'Camera is unavailable on this device ($e). Please use Upload from Gallery / Files.',
    };
  }
}

Future<bool> downloadPlatformRecordFile({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) async {
  if (bytes.isEmpty || fileName.trim().isEmpty) return false;

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      final bool? ok = await _recordFilesChannel.invokeMethod<bool>(
        'saveAndOpenRecordFile',
        <String, dynamic>{
          'bytes': bytes,
          'fileName': fileName.trim(),
          'mimeType': mimeType.trim(),
        },
      );
      return ok == true;
    } on PlatformException catch (e) {
      debugPrint('⚠️ Android record save/open failed: ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  return false;
}
