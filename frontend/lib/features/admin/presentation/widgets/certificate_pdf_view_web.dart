// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;
import 'package:flutter/material.dart';

/// Web in-app PDF viewer using an ephemeral private Blob URL inside an iframe.
/// Never exposes any public storage URL; revokes the Blob URL automatically on dispose.
class CertificatePdfDocumentView extends StatefulWidget {
  final Uint8List bytes;
  final String fileName;
  final int currentPage;
  final int totalPages;
  final int zoomPercent;
  final bool fitToScreen;

  const CertificatePdfDocumentView({
    super.key,
    required this.bytes,
    required this.fileName,
    required this.currentPage,
    required this.totalPages,
    required this.zoomPercent,
    required this.fitToScreen,
  });

  @override
  State<CertificatePdfDocumentView> createState() =>
      _CertificatePdfDocumentViewState();
}

class _CertificatePdfDocumentViewState
    extends State<CertificatePdfDocumentView> {
  static int _viewCounter = 0;
  late String _blobUrl;
  late String _viewType;
  html.IFrameElement? _iframe;

  @override
  void initState() {
    super.initState();
    final blob = html.Blob([widget.bytes], 'application/pdf');
    _blobUrl = html.Url.createObjectUrlFromBlob(blob);
    _registerFrame();
  }

  String _buildFragmentSrc() {
    final zoomParam = widget.fitToScreen ? 'page-fit' : '${widget.zoomPercent}';
    return '$_blobUrl#page=${widget.currentPage}&zoom=$zoomParam&view=Fit&navpanes=0';
  }

  void _registerFrame() {
    _viewCounter++;
    _viewType = 'gs-admin-cert-pdf-view-$_viewCounter';
    final src = _buildFragmentSrc();
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) {
      final frame = html.IFrameElement()
        ..src = src
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.backgroundColor = '#F1F5F9'
        ..style.borderRadius = '10px';
      _iframe = frame;
      return frame;
    });
  }

  @override
  void didUpdateWidget(covariant CertificatePdfDocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentPage != widget.currentPage ||
        oldWidget.zoomPercent != widget.zoomPercent ||
        oldWidget.fitToScreen != widget.fitToScreen) {
      // Re-registering iframe view guarantees Chromium PDF plugin applies the new #page & #zoom fragment cleanly
      setState(() {
        _registerFrame();
      });
    }
  }

  @override
  void dispose() {
    _iframe = null;
    try {
      html.Url.revokeObjectUrl(_blobUrl);
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('admin_cert_pdf_viewer_surface'),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: HtmlElementView(
        key: ValueKey(_viewType),
        viewType: _viewType,
      ),
    );
  }
}
