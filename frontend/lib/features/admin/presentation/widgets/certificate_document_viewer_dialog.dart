import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/record_file_helper.dart';
import 'certificate_pdf_view.dart';

/// In-app Admin Certificate Document Viewer Dialog.
/// - Renders real uploaded PDFs inline with Zoom, Fit-to-Screen, and Page Navigation.
/// - Renders real uploaded JPG/JPEG/PNG images inside an InteractiveViewer with Zoom & Fit-to-Screen.
/// - Validates real binary signatures; displays a clear error if missing/corrupt (never dummy content).
/// - Provides Download Certificate plus optional direct Approve / Reject actions after inspection.
class CertificateDocumentViewerDialog extends StatefulWidget {
  final String fileName;
  final String mimeType;
  final Uint8List bytes;
  final String entityLabel;
  final bool canApprove;
  final Future<void> Function()? onApprove;
  final Future<void> Function()? onReject;

  const CertificateDocumentViewerDialog({
    super.key,
    required this.fileName,
    required this.mimeType,
    required this.bytes,
    required this.entityLabel,
    this.canApprove = false,
    this.onApprove,
    this.onReject,
  });

  static bool isValidPdfBytes(Uint8List bytes) {
    if (bytes.length < 5) return false;
    // %PDF-
    return bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46 &&
        bytes[4] == 0x2D;
  }

  static bool isValidImageBytes(Uint8List bytes) {
    if (bytes.length < 4) return false;
    final isPng = bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47;
    final isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    return isPng || isJpeg;
  }

  /// Estimate PDF page count from actual PDF bytes (/Type /Page entries or /Count N).
  static int detectPdfPageCount(Uint8List bytes) {
    try {
      final text = latin1.decode(bytes, allowInvalid: true);
      final leafPages = RegExp(r'/Type\s*/Page(?![a-zA-Z])').allMatches(text).length;
      if (leafPages > 0) return leafPages;
      final countMatches = RegExp(r'/Count\s+(\d+)').allMatches(text);
      int maxCount = 0;
      for (final m in countMatches) {
        final v = int.tryParse(m.group(1) ?? '') ?? 0;
        if (v > maxCount) maxCount = v;
      }
      if (maxCount > 0) return maxCount;
    } catch (_) {}
    return 1;
  }

  @override
  State<CertificateDocumentViewerDialog> createState() =>
      _CertificateDocumentViewerDialogState();
}

class _CertificateDocumentViewerDialogState
    extends State<CertificateDocumentViewerDialog> {
  final TransformationController _imageTransformCtrl = TransformationController();
  int _zoomPercent = 100;
  bool _fitToScreen = true;
  int _currentPage = 1;
  int _totalPages = 1;
  bool _isDownloading = false;
  bool _isSubmittingDecision = false;
  String? _documentError;
  late bool _isPdf;
  late bool _isImage;

  @override
  void initState() {
    super.initState();
    final mimeLower = widget.mimeType.trim().toLowerCase();
    final nameLower = widget.fileName.trim().toLowerCase();
    _isPdf = mimeLower.contains('pdf') || nameLower.endsWith('.pdf');
    _isImage = mimeLower.startsWith('image/') ||
        nameLower.endsWith('.png') ||
        nameLower.endsWith('.jpg') ||
        nameLower.endsWith('.jpeg');

    if (widget.bytes.isEmpty) {
      _documentError = 'Certificate document is empty or missing from storage.';
    } else if (_isPdf) {
      if (!CertificateDocumentViewerDialog.isValidPdfBytes(widget.bytes)) {
        _documentError = 'Unable to open PDF: uploaded file does not have a valid PDF signature.';
      } else {
        _totalPages = CertificateDocumentViewerDialog.detectPdfPageCount(widget.bytes);
      }
    } else if (_isImage) {
      if (!CertificateDocumentViewerDialog.isValidImageBytes(widget.bytes)) {
        _documentError = 'Unable to open image: uploaded file is corrupted or unsupported.';
      }
    } else {
      _documentError = 'Unsupported certificate format (${widget.mimeType}). Only PDF, JPG, JPEG, and PNG are supported.';
    }
  }

  @override
  void dispose() {
    _imageTransformCtrl.dispose();
    super.dispose();
  }

  void _applyImageScale(double scale) {
    _imageTransformCtrl.value = Matrix4.identity()..scaleByDouble(scale, scale, 1.0, 1.0);
  }

  void _zoomIn() {
    setState(() {
      _fitToScreen = false;
      _zoomPercent = (_zoomPercent + 25).clamp(50, 300);
    });
    if (_isImage) _applyImageScale(_zoomPercent / 100.0);
  }

  void _zoomOut() {
    setState(() {
      _fitToScreen = false;
      _zoomPercent = (_zoomPercent - 25).clamp(50, 300);
    });
    if (_isImage) _applyImageScale(_zoomPercent / 100.0);
  }

  void _resetFitToScreen() {
    setState(() {
      _fitToScreen = true;
      _zoomPercent = 100;
    });
    if (_isImage) _imageTransformCtrl.value = Matrix4.identity();
  }

  void _prevPage() {
    if (_currentPage <= 1) return;
    setState(() => _currentPage--);
  }

  void _nextPage() {
    if (_currentPage >= _totalPages) return;
    setState(() => _currentPage++);
  }

  Future<void> _downloadDocument() async {
    if (_isDownloading || widget.bytes.isEmpty) return;
    setState(() => _isDownloading = true);
    try {
      await RecordFileHelper.downloadOrOpenFile(
        bytes: widget.bytes,
        fileName: widget.fileName,
        mimeType: widget.mimeType,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Downloaded ${widget.fileName} securely.'),
            backgroundColor: AppTheme.gsNavy,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to download certificate: $e'),
            backgroundColor: AppTheme.gsRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final dialogWidth = (screenSize.width * 0.92).clamp(320.0, 860.0);
    final dialogHeight = (screenSize.height * 0.86).clamp(420.0, 740.0);
    final hasValidDoc = _documentError == null;

    return Dialog(
      key: const Key('admin_cert_viewer_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
              child: Row(
                children: [
                  Icon(
                    _isImage ? Icons.image_outlined : Icons.picture_as_pdf_rounded,
                    color: _isImage ? AppTheme.gsNavy : AppTheme.gsRed,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.fileName,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.gsNavy,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${widget.entityLabel} · ${RecordFileHelper.formatFileSize(widget.bytes.length)}',
                          style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('admin_cert_viewer_close_icon'),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(hasValidDoc),
                    icon: const Icon(Icons.close_rounded, color: AppTheme.gsNavy),
                  ),
                ],
              ),
            ),

            // Interactive Toolbar (Zoom, Fit-to-Screen, PDF Page Navigation)
            if (hasValidDoc)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  border: Border.symmetric(
                    horizontal: BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // Zoom & Fit-to-Screen controls
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: const Key('admin_cert_zoom_out_btn'),
                          tooltip: 'Zoom Out',
                          visualDensity: VisualDensity.compact,
                          onPressed: _zoomPercent > 50 ? _zoomOut : null,
                          icon: const Icon(Icons.zoom_out_rounded, size: 19),
                        ),
                        Container(
                          key: const Key('admin_cert_zoom_label'),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Text(
                            _fitToScreen ? 'Fit' : '$_zoomPercent%',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.gsNavy,
                            ),
                          ),
                        ),
                        IconButton(
                          key: const Key('admin_cert_zoom_in_btn'),
                          tooltip: 'Zoom In',
                          visualDensity: VisualDensity.compact,
                          onPressed: _zoomPercent < 300 ? _zoomIn : null,
                          icon: const Icon(Icons.zoom_in_rounded, size: 19),
                        ),
                        TextButton.icon(
                          key: const Key('admin_cert_fit_btn'),
                          onPressed: _resetFitToScreen,
                          icon: const Icon(Icons.fit_screen_rounded, size: 16),
                          label: const Text('Fit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.gsNavy,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                          ),
                        ),
                      ],
                    ),

                    // PDF Page Navigation
                    if (_isPdf)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: const Key('admin_cert_prev_page_btn'),
                            tooltip: 'Previous Page',
                            visualDensity: VisualDensity.compact,
                            onPressed: _currentPage > 1 ? _prevPage : null,
                            icon: const Icon(Icons.chevron_left_rounded, size: 20),
                          ),
                          Text(
                            'Page $_currentPage / $_totalPages',
                            key: const Key('admin_cert_page_indicator'),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.gsNavy,
                            ),
                          ),
                          IconButton(
                            key: const Key('admin_cert_next_page_btn'),
                            tooltip: 'Next Page',
                            visualDensity: VisualDensity.compact,
                            onPressed: _currentPage < _totalPages ? _nextPage : null,
                            icon: const Icon(Icons.chevron_right_rounded, size: 20),
                          ),
                        ],
                      ),
                  ],
                ),
              ),

            // Document Canvas
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: !hasValidDoc
                    ? Center(
                        child: Container(
                          key: const Key('admin_cert_viewer_error'),
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFFECACA)),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.error_outline_rounded, size: 42, color: AppTheme.gsRed),
                              const SizedBox(height: 10),
                              Text(
                                _documentError!,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.gsRed,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    : _isImage
                        ? Container(
                            key: const Key('admin_cert_image_viewer_surface'),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InteractiveViewer(
                              transformationController: _imageTransformCtrl,
                              minScale: 0.5,
                              maxScale: 4.0,
                              boundaryMargin: const EdgeInsets.all(40),
                              child: Center(
                                child: Image.memory(
                                  widget.bytes,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, __, ___) => const Padding(
                                    padding: EdgeInsets.all(24),
                                    child: Text(
                                      'Unable to render image certificate. File may be corrupted.',
                                      style: TextStyle(color: AppTheme.gsRed, fontWeight: FontWeight.w700),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : CertificatePdfDocumentView(
                            bytes: widget.bytes,
                            fileName: widget.fileName,
                            currentPage: _currentPage,
                            totalPages: _totalPages,
                            zoomPercent: _zoomPercent,
                            fitToScreen: _fitToScreen,
                          ),
              ),
            ),

            // Footer Action Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSubmittingDecision ? null : () => Navigator.of(context).pop(hasValidDoc),
                    child: const Text('Close'),
                  ),
                  if (hasValidDoc)
                    OutlinedButton.icon(
                      key: const Key('admin_cert_preview_download_btn'),
                      onPressed: _isDownloading ? null : _downloadDocument,
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: Text(_isDownloading ? 'Downloading...' : 'Download Certificate'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.gsNavy,
                        side: const BorderSide(color: AppTheme.gsNavy),
                      ),
                    ),
                  if (widget.onReject != null)
                    ElevatedButton.icon(
                      key: const Key('admin_cert_viewer_reject_btn'),
                      onPressed: _isSubmittingDecision
                          ? null
                          : () async {
                              Navigator.of(context).pop(hasValidDoc);
                              await widget.onReject!();
                            },
                      icon: const Icon(Icons.cancel_outlined, size: 16),
                      label: const Text('Reject'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsRed,
                        foregroundColor: Colors.white,
                        elevation: 0,
                      ),
                    ),
                  if (hasValidDoc && widget.canApprove && widget.onApprove != null)
                    ElevatedButton.icon(
                      key: const Key('admin_cert_viewer_approve_btn'),
                      onPressed: _isSubmittingDecision
                          ? null
                          : () async {
                              final navigator = Navigator.of(context);
                              setState(() => _isSubmittingDecision = true);
                              try {
                                await widget.onApprove!();
                              } finally {
                                if (mounted) {
                                  navigator.pop(true);
                                }
                              }
                            },
                      icon: _isSubmittingDecision
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_circle_outline_rounded, size: 16),
                      label: Text(_isSubmittingDecision ? 'Approving...' : 'Approve'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF047857),
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: const Color(0xFF047857).withValues(alpha: 0.65),
                        disabledForegroundColor: Colors.white,
                        elevation: 0,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
