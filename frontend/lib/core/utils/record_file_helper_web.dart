// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'dart:typed_data';

Future<Map<String, dynamic>?> _readHtmlFile(html.File file) async {
  final completer = Completer<Map<String, dynamic>?>();
  final reader = html.FileReader();
  reader.onLoadEnd.listen((_) {
    try {
      final result = reader.result;
      Uint8List bytes = Uint8List(0);
      if (result is Uint8List) {
        bytes = result;
      } else if (result is ByteBuffer) {
        bytes = result.asUint8List();
      } else if (result is List<int>) {
        bytes = Uint8List.fromList(result);
      }
      if (!completer.isCompleted) {
        completer.complete({
          'name': file.name,
          'mimeType': file.type,
          'bytes': bytes,
          'sizeBytes': bytes.isNotEmpty ? bytes.length : file.size,
        });
      }
    } catch (_) {
      if (!completer.isCompleted) completer.complete(null);
    }
  });
  reader.onError.listen((_) {
    if (!completer.isCompleted) completer.complete(null);
  });
  reader.readAsArrayBuffer(file);
  return completer.future;
}

Future<Map<String, dynamic>?> pickPlatformRecordFile() async {
  final list = await pickPlatformMultipleRecordFiles(allowMultiple: false);
  return list.isEmpty ? null : list.first;
}

Future<List<Map<String, dynamic>>> pickPlatformMultipleRecordFiles({
  bool allowMultiple = true,
}) async {
  final completer = Completer<List<Map<String, dynamic>>>();
  final input = html.FileUploadInputElement()
    ..accept = '.jpg,.jpeg,.png,.pdf,image/jpeg,image/png,application/pdf'
    ..multiple = allowMultiple
    ..style.display = 'none';

  input.onChange.listen((_) async {
    try {
      final files = input.files;
      if (files == null || files.isEmpty) {
        if (!completer.isCompleted) completer.complete(const []);
        return;
      }
      final results = <Map<String, dynamic>>[];
      for (final file in files) {
        final read = await _readHtmlFile(file);
        if (read != null) results.add(read);
      }
      if (!completer.isCompleted) completer.complete(results);
    } catch (_) {
      if (!completer.isCompleted) completer.complete(const []);
    } finally {
      input.remove();
    }
  });

  html.document.body?.append(input);
  input.click();
  return completer.future;
}

/// Opens a live WebRTC browser camera capture overlay (Desktop Chrome & Mobile Web)
/// with Front/Rear camera switch, live preview, Capture button, and graceful permission-denied handling.
Future<Map<String, dynamic>?> capturePlatformCameraPhoto({
  bool useFrontCamera = false,
}) async {
  final mediaDevices = html.window.navigator.mediaDevices;
  if (mediaDevices == null) {
    return {
      'permissionDenied': false,
      'error': 'Browser camera API is not available on this connection. Please use Upload from Gallery / Files.',
    };
  }

  bool currentFront = useFrontCamera;
  html.MediaStream? activeStream;

  Future<html.MediaStream> openStream(bool front) async {
    try {
      return await mediaDevices.getUserMedia({
        'video': {
          'facingMode': front ? 'user' : 'environment',
          'width': {'ideal': 1920},
          'height': {'ideal': 1080},
        },
        'audio': false,
      });
    } catch (_) {
      // Fallback to default webcam without facingMode constraint (e.g., laptop webcam)
      return await mediaDevices.getUserMedia({'video': true, 'audio': false});
    }
  }

  try {
    activeStream = await openStream(currentFront);
  } catch (e) {
    final msg = e.toString().toLowerCase();
    final isDenied = msg.contains('notallowed') ||
        msg.contains('permission') ||
        msg.contains('denied') ||
        msg.contains('security');
    final isNotFound = msg.contains('notfound') || msg.contains('devicesnotfound');
    return {
      'permissionDenied': isDenied,
      'error': isDenied
          ? 'Camera permission was denied in your browser. Allow camera access in Chrome site settings or use Upload from Gallery / Files.'
          : (isNotFound
              ? 'No camera device was detected on this computer. Please use Upload from Gallery / Files.'
              : 'Unable to start browser camera. Please allow camera access or use Upload from Gallery / Files.'),
    };
  }

  final completer = Completer<Map<String, dynamic>?>();

  void stopTracks() {
    try {
      activeStream?.getTracks().forEach((t) => t.stop());
    } catch (_) {}
    activeStream = null;
  }

  final overlay = html.DivElement()
    ..style.position = 'fixed'
    ..style.top = '0'
    ..style.right = '0'
    ..style.bottom = '0'
    ..style.left = '0'
    ..style.zIndex = '999999'
    ..style.background = 'rgba(15, 23, 42, 0.92)'
    ..style.display = 'flex'
    ..style.flexDirection = 'column'
    ..style.alignItems = 'center'
    ..style.justifyContent = 'center'
    ..style.padding = '16px'
    ..style.fontFamily = 'system-ui, -apple-system, sans-serif';

  final card = html.DivElement()
    ..style.width = 'min(540px, 100%)'
    ..style.background = '#0F172A'
    ..style.borderRadius = '20px'
    ..style.overflow = 'hidden'
    ..style.border = '1px solid rgba(255,255,255,0.14)'
    ..style.boxShadow = '0 24px 60px rgba(0,0,0,0.45)';

  final header = html.DivElement()
    ..style.display = 'flex'
    ..style.alignItems = 'center'
    ..style.justifyContent = 'space-between'
    ..style.padding = '14px 16px'
    ..style.color = '#FFFFFF'
    ..style.fontWeight = '700'
    ..style.fontSize = '15px';
  header.append(html.SpanElement()..text = 'GS HEALTH — Capture Medical Document');

  final closeBtn = html.ButtonElement()
    ..text = '✕'
    ..style.background = 'rgba(255,255,255,0.12)'
    ..style.color = '#FFFFFF'
    ..style.border = 'none'
    ..style.borderRadius = '999px'
    ..style.width = '32px'
    ..style.height = '32px'
    ..style.cursor = 'pointer'
    ..style.fontSize = '14px';
  header.append(closeBtn);

  final video = html.VideoElement()
    ..autoplay = true
    ..muted = true
    ..setAttribute('playsinline', 'true')
    ..style.width = '100%'
    ..style.maxHeight = '62vh'
    ..style.background = '#000'
    ..style.display = 'block'
    ..style.objectFit = 'contain';
  video.srcObject = activeStream;

  final controls = html.DivElement()
    ..style.display = 'flex'
    ..style.alignItems = 'center'
    ..style.justifyContent = 'space-between'
    ..style.gap = '10px'
    ..style.padding = '14px 16px'
    ..style.background = '#0B1220';

  final flipBtn = html.ButtonElement()
    ..text = 'Switch Camera'
    ..style.padding = '10px 14px'
    ..style.borderRadius = '12px'
    ..style.border = '1px solid rgba(255,255,255,0.22)'
    ..style.background = 'rgba(255,255,255,0.08)'
    ..style.color = '#FFFFFF'
    ..style.fontWeight = '600'
    ..style.cursor = 'pointer';

  final captureBtn = html.ButtonElement()
    ..text = 'Capture Photo'
    ..style.flex = '1'
    ..style.padding = '11px 18px'
    ..style.borderRadius = '12px'
    ..style.border = 'none'
    ..style.background = '#012A58'
    ..style.color = '#FFFFFF'
    ..style.fontWeight = '700'
    ..style.fontSize = '14px'
    ..style.cursor = 'pointer';

  final cancelBtn = html.ButtonElement()
    ..text = 'Cancel'
    ..style.padding = '10px 14px'
    ..style.borderRadius = '12px'
    ..style.border = '1px solid rgba(255,255,255,0.22)'
    ..style.background = 'transparent'
    ..style.color = '#CBD5E1'
    ..style.fontWeight = '600'
    ..style.cursor = 'pointer';

  void closeWith(Map<String, dynamic>? result) {
    stopTracks();
    overlay.remove();
    if (!completer.isCompleted) {
      completer.complete(result);
    }
  }

  closeBtn.onClick.listen((_) => closeWith({'cancelled': true}));
  cancelBtn.onClick.listen((_) => closeWith({'cancelled': true}));

  flipBtn.onClick.listen((_) async {
    currentFront = !currentFront;
    stopTracks();
    try {
      activeStream = await openStream(currentFront);
      video.srcObject = activeStream;
    } catch (_) {
      closeWith({
        'permissionDenied': false,
        'error': 'Unable to switch camera on this device.',
      });
    }
  });

  captureBtn.onClick.listen((_) {
    try {
      final w = video.videoWidth > 0 ? video.videoWidth : 1280;
      final h = video.videoHeight > 0 ? video.videoHeight : 720;
      final canvas = html.CanvasElement(width: w, height: h);
      canvas.context2D.drawImageScaled(video, 0, 0, w, h);
      final dataUrl = canvas.toDataUrl('image/jpeg', 0.90);
      final comma = dataUrl.indexOf(',');
      if (comma == -1) {
        closeWith({'error': 'Failed to encode captured photo.'});
        return;
      }
      final bytes = base64Decode(dataUrl.substring(comma + 1));
      closeWith({
        'name': 'camera_scan_${DateTime.now().millisecondsSinceEpoch}.jpg',
        'mimeType': 'image/jpeg',
        'bytes': bytes,
        'sizeBytes': bytes.length,
      });
    } catch (e) {
      closeWith({'error': 'Failed to capture photo from camera: $e'});
    }
  });

  controls
    ..append(flipBtn)
    ..append(captureBtn)
    ..append(cancelBtn);
  card
    ..append(header)
    ..append(video)
    ..append(controls);
  overlay.append(card);
  html.document.body?.append(overlay);

  return completer.future;
}

Future<bool> downloadPlatformRecordFile({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) async {
  try {
    final safeMime = mimeType.isNotEmpty ? mimeType : 'application/octet-stream';
    final blob = html.Blob([bytes], safeMime);
    final objectUrl = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: objectUrl)
      ..setAttribute('download', fileName)
      ..style.display = 'none';
    html.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    Future<void>.delayed(const Duration(seconds: 2), () {
      try {
        html.Url.revokeObjectUrl(objectUrl);
      } catch (_) {}
    });
    return true;
  } catch (_) {
    try {
      final safeMime = mimeType.isNotEmpty ? mimeType : 'application/octet-stream';
      final dataUri = 'data:$safeMime;base64,${base64Encode(bytes)}';
      final anchor = html.AnchorElement(href: dataUri)
        ..setAttribute('download', fileName)
        ..style.display = 'none';
      html.document.body?.append(anchor);
      anchor.click();
      anchor.remove();
      return true;
    } catch (_) {
      return false;
    }
  }
}
