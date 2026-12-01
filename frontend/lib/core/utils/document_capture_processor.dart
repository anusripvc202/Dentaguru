import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'record_file_helper.dart';

/// Pure-Flutter / pure-Dart image adjustment (rotate, crop) and multi-page PDF builder.
/// Works identically across Android APK, Flutter Web, Desktop Chrome, and headless widget tests
/// with zero platform-specific native dependencies.
class DocumentCaptureProcessor {
  DocumentCaptureProcessor._();

  /// Rotates a PNG/JPEG image clockwise by [quarterTurns] (1 = 90° CW, 2 = 180°, 3 = 270° CW / 90° CCW).
  static Future<Uint8List> rotateImageBytes(
    Uint8List sourceBytes, {
    int quarterTurns = 1,
  }) async {
    final turns = ((quarterTurns % 4) + 4) % 4;
    if (turns == 0) return sourceBytes;

    final codec = await ui.instantiateImageCodec(sourceBytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final bool swapDims = turns == 1 || turns == 3;
      final int outW = swapDims ? image.height : image.width;
      final int outH = swapDims ? image.width : image.height;

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.translate(outW / 2.0, outH / 2.0);
      canvas.rotate(turns * 1.5707963267948966); // pi / 2
      canvas.drawImage(
        image,
        ui.Offset(-image.width / 2.0, -image.height / 2.0),
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );

      final picture = recorder.endRecording();
      final outImage = await picture.toImage(outW, outH);
      try {
        final byteData = await outImage.toByteData(format: ui.ImageByteFormat.png);
        if (byteData == null) return sourceBytes;
        return byteData.buffer.asUint8List();
      } finally {
        outImage.dispose();
        picture.dispose();
      }
    } finally {
      image.dispose();
    }
  }

  /// Crops a PNG/JPEG image using normalized margins (0.0 to 0.35 on each side).
  static Future<Uint8List> cropImageMargins(
    Uint8List sourceBytes, {
    double marginFraction = 0.08,
  }) async {
    final frac = marginFraction.clamp(0.0, 0.35);
    if (frac <= 0.001) return sourceBytes;

    final codec = await ui.instantiateImageCodec(sourceBytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final double dx = image.width * frac;
      final double dy = image.height * frac;
      final int outW = (image.width - 2 * dx).round().clamp(1, image.width);
      final int outH = (image.height - 2 * dy).round().clamp(1, image.height);

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final srcRect = ui.Rect.fromLTWH(dx, dy, outW.toDouble(), outH.toDouble());
      final dstRect = ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble());
      canvas.drawImageRect(
        image,
        srcRect,
        dstRect,
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );

      final picture = recorder.endRecording();
      final outImage = await picture.toImage(outW, outH);
      try {
        final byteData = await outImage.toByteData(format: ui.ImageByteFormat.png);
        if (byteData == null) return sourceBytes;
        return byteData.buffer.asUint8List();
      } finally {
        outImage.dispose();
        picture.dispose();
      }
    } finally {
      image.dispose();
    }
  }

  /// Parses JPEG pixel dimensions (width, height) from SOF0/SOF1/SOF2 markers.
  static ({int width, int height})? tryParseJpegDimensions(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
    int offset = 2;
    while (offset + 9 < bytes.length) {
      if (bytes[offset] != 0xFF) {
        offset++;
        continue;
      }
      final marker = bytes[offset + 1];
      // Standalone markers without length
      if (marker == 0xD8 || marker == 0xD9 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        offset += 2;
        continue;
      }
      if (offset + 3 >= bytes.length) break;
      final segLen = (bytes[offset + 2] << 8) | bytes[offset + 3];
      if (segLen < 2) break;
      // SOF0 (0xC0), SOF1 (0xC1), SOF2 (0xC2)
      if (marker == 0xC0 || marker == 0xC1 || marker == 0xC2) {
        if (offset + 8 < bytes.length) {
          final height = (bytes[offset + 5] << 8) | bytes[offset + 6];
          final width = (bytes[offset + 7] << 8) | bytes[offset + 8];
          if (width > 0 && height > 0) {
            return (width: width, height: height);
          }
        }
        break;
      }
      offset += 2 + segLen;
    }
    return null;
  }

  /// Combines one or more captured/uploaded image pages into a single standards-compliant `%PDF-1.4` document.
  /// - Raw JPEG pages are embedded natively via `/DCTDecode` (compact & fast).
  /// - PNG or rotated/cropped pages are decoded cleanly to RGB streams on A4 pages (scaled down to max 1200px wide for compact file size).
  static Future<Uint8List> combineImagesToPdf(
    List<PickedRecordFile> imagePages, {
    String documentTitle = 'GS HEALTH Document',
  }) async {
    if (imagePages.isEmpty) {
      throw ArgumentError('At least one image page is required to build a PDF.');
    }

    final preparedPages = <PdfImagePage>[];
    for (final page in imagePages) {
      final jpegDims = tryParseJpegDimensions(page.bytes);
      if (jpegDims != null) {
        preparedPages.add(PdfImagePage(
          width: jpegDims.width,
          height: jpegDims.height,
          streamBytes: page.bytes,
          isJpeg: true,
        ));
      } else {
        // Decode PNG / non-JPEG image via Flutter's built-in codec and downscale if needed
        final codec = await ui.instantiateImageCodec(page.bytes, targetWidth: 1000);
        final frame = await codec.getNextFrame();
        final img = frame.image;
        try {
          final rgbaData = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (rgbaData == null) continue;
          final rgba = rgbaData.buffer.asUint8List();
          final pixelCount = img.width * img.height;
          final rgb = Uint8List(pixelCount * 3);
          for (int i = 0, j = 0; i < pixelCount; i++, j += 3) {
            final base = i * 4;
            final alpha = rgba[base + 3];
            if (alpha == 255) {
              rgb[j] = rgba[base];
              rgb[j + 1] = rgba[base + 1];
              rgb[j + 2] = rgba[base + 2];
            } else {
              // Composite semi-transparent pixels onto crisp white paper background
              final inv = 255 - alpha;
              rgb[j] = ((rgba[base] * alpha + 255 * inv) ~/ 255).clamp(0, 255);
              rgb[j + 1] = ((rgba[base + 1] * alpha + 255 * inv) ~/ 255).clamp(0, 255);
              rgb[j + 2] = ((rgba[base + 2] * alpha + 255 * inv) ~/ 255).clamp(0, 255);
            }
          }
          preparedPages.add(PdfImagePage(
            width: img.width,
            height: img.height,
            streamBytes: rgb,
            isJpeg: false,
          ));
        } finally {
          img.dispose();
        }
      }
    }

    if (preparedPages.isEmpty) {
      throw StateError('No valid image pages could be encoded into PDF.');
    }

    return buildPdfFromPreparedPages(preparedPages, documentTitle: documentTitle);
  }

  /// Low-level deterministic PDF-1.4 writer (also directly unit-testable).
  @visibleForTesting
  static Uint8List buildPdfFromPreparedPages(
    List<PdfImagePage> pages, {
    String documentTitle = 'GS HEALTH Document',
  }) {
    const double pageW = 595.28; // A4 width in pt
    const double pageH = 841.89; // A4 height in pt
    const double margin = 24.0;

    final out = BytesBuilder(copy: false);
    final offsets = <int>[];

    void writeStr(String s) => out.add(latin1.encode(s));

    writeStr('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');

    // Object numbering:
    // 1 = Catalog
    // 2 = Pages
    // For each page i (0..n-1):
    //   imgObj     = 3 + i*3
    //   contentObj = 4 + i*3
    //   pageObj    = 5 + i*3
    final int n = pages.length;
    final pageObjIds = List<int>.generate(n, (i) => 5 + i * 3);

    void beginObj(int id) {
      offsets.add(out.length);
      writeStr('$id 0 obj\n');
    }

    // 1: Catalog
    beginObj(1);
    writeStr('<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');

    // 2: Pages
    beginObj(2);
    writeStr('<< /Type /Pages /Count $n /Kids [${pageObjIds.map((id) => '$id 0 R').join(' ')}] >>\nendobj\n');

    for (int i = 0; i < n; i++) {
      final p = pages[i];
      final imgObjId = 3 + i * 3;
      final contentObjId = 4 + i * 3;
      final pageObjId = 5 + i * 3;

      // Image XObject
      beginObj(imgObjId);
      final filterEntry = p.isJpeg ? '/Filter /DCTDecode ' : '';
      writeStr(
        '<< /Type /XObject /Subtype /Image /Width ${p.width} /Height ${p.height} '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 $filterEntry/Length ${p.streamBytes.length} >>\nstream\n',
      );
      out.add(p.streamBytes);
      writeStr('\nendstream\nendobj\n');

      // Fit image inside A4 page keeping aspect ratio
      const double maxW = pageW - 2 * margin;
      const double maxH = pageH - 2 * margin;
      final double scale = (maxW / p.width) < (maxH / p.height) ? (maxW / p.width) : (maxH / p.height);
      final double drawW = p.width * scale;
      final double drawH = p.height * scale;
      final double drawX = (pageW - drawW) / 2.0;
      final double drawY = (pageH - drawH) / 2.0;

      final contentStream = 'q\n'
          '${drawW.toStringAsFixed(2)} 0 0 ${drawH.toStringAsFixed(2)} '
          '${drawX.toStringAsFixed(2)} ${drawY.toStringAsFixed(2)} cm\n'
          '/Im0 Do\n'
          'Q\n';
      final contentBytes = latin1.encode(contentStream);

      // Content Stream Object
      beginObj(contentObjId);
      writeStr('<< /Length ${contentBytes.length} >>\nstream\n');
      out.add(contentBytes);
      writeStr('endstream\nendobj\n');

      // Page Object
      beginObj(pageObjId);
      writeStr(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pageW.toStringAsFixed(2)} ${pageH.toStringAsFixed(2)}] '
        '/Resources << /XObject << /Im0 $imgObjId 0 R >> >> /Contents $contentObjId 0 R >>\nendobj\n',
      );
    }

    // Cross-reference table
    final xrefOffset = out.length;
    final totalObjs = offsets.length + 1;
    writeStr('xref\n0 $totalObjs\n');
    writeStr('0000000000 65535 f \n');
    for (final off in offsets) {
      writeStr('${off.toString().padLeft(10, '0')} 00000 n \n');
    }
    writeStr(
      'trailer\n<< /Size $totalObjs /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF\n',
    );

    return out.takeBytes();
  }
}

class PdfImagePage {
  final int width;
  final int height;
  final Uint8List streamBytes;
  final bool isJpeg;

  const PdfImagePage({
    required this.width,
    required this.height,
    required this.streamBytes,
    required this.isJpeg,
  });
}
