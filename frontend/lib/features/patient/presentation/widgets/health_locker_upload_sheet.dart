import 'package:flutter/material.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/responsive_modal_sheet.dart';
import '../../../../core/utils/document_capture_processor.dart';
import '../../../../core/utils/record_file_helper.dart';

enum HealthLockerUploadSection {
  healthRecords,
  prescriptions,
  medicalReports,
}

/// Unified Camera Capture & Document Upload Modal Sheet for GS HEALTH Health Locker.
/// Supports Health Records, Prescriptions, and Medical Reports with:
/// - Two separate upload options: Take Photo / Use Camera & Upload from Gallery / Files
/// - Front / Rear camera preference
/// - Captured photo preview with Rotate, Crop, Retake, and Use Photo controls
/// - Multi-page document capture with optional combine-to-single-PDF
/// - Category-specific metadata fields (Title, Description, Doctor Name, Hospital/Lab Name, Date)
/// - Upload progress bar, graceful permission denial & network failure handling.
class HealthLockerUploadSheet extends StatefulWidget {
  final HealthLockerUploadSection initialSection;
  final Map<String, dynamic>? existingRecord;
  final VoidCallback? onSuccess;

  const HealthLockerUploadSheet({
    super.key,
    this.initialSection = HealthLockerUploadSection.medicalReports,
    this.existingRecord,
    this.onSuccess,
  });

  static Future<bool?> show(
    BuildContext context, {
    HealthLockerUploadSection initialSection = HealthLockerUploadSection.medicalReports,
    Map<String, dynamic>? existingRecord,
    VoidCallback? onSuccess,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => HealthLockerUploadSheet(
        initialSection: initialSection,
        existingRecord: existingRecord,
        onSuccess: onSuccess,
      ),
    );
  }

  @override
  State<HealthLockerUploadSheet> createState() => _HealthLockerUploadSheetState();
}

class _HealthLockerUploadSheetState extends State<HealthLockerUploadSheet> {
  final PatientProblemService _patientService = PatientProblemService();

  late HealthLockerUploadSection _section;
  late String _selectedCategory;

  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _doctorNameController = TextEditingController();
  final _hospitalOrLabController = TextEditingController();

  DateTime? _recordDate;
  bool _useFrontCamera = false;
  bool _combinePagesAsPdf = true;

  /// Selected or camera-captured files/pages waiting to be uploaded
  final List<PickedRecordFile> _pages = [];
  bool _hasCameraCapturedPages = false;

  bool _isCapturing = false;
  bool _isSubmitting = false;
  double _uploadProgress = 0.0;
  String? _errorMessage;
  bool _cameraPermissionDenied = false;

  bool get _isEdit => widget.existingRecord != null;

  static const Map<HealthLockerUploadSection, List<String>> _sectionCategories = {
    HealthLockerUploadSection.healthRecords: [
      'Health Record',
      'Clinical Document',
      'Treatment Documents',
      'Other',
    ],
    HealthLockerUploadSection.prescriptions: [
      'Prescription',
    ],
    HealthLockerUploadSection.medicalReports: [
      'Medical Report',
      'Lab Report',
      'X-Ray / Scan',
      'Dental X-ray',
      'Dental Report',
    ],
  };

  @override
  void initState() {
    super.initState();
    _section = widget.initialSection;
    final existing = widget.existingRecord;
    if (existing != null) {
      final rawCat = (existing['category'] ?? '').toString().trim();
      _section = _inferSectionFromCategory(rawCat);
      _selectedCategory = _sectionCategories[_section]!.contains(rawCat)
          ? rawCat
          : _sectionCategories[_section]!.first;
      _titleController.text = (existing['title'] ?? '').toString();
      _descriptionController.text = (existing['description'] ?? '').toString();
      _doctorNameController.text = (existing['doctorName'] ?? '').toString();
      _hospitalOrLabController.text = (existing['hospitalOrLabName'] ?? existing['clinicName'] ?? '').toString();
      final rawDate = (existing['recordDate'] ?? '').toString().trim();
      if (rawDate.isNotEmpty) {
        _recordDate = DateTime.tryParse(rawDate);
      }
    } else {
      _selectedCategory = _sectionCategories[_section]!.first;
    }
  }

  HealthLockerUploadSection _inferSectionFromCategory(String cat) {
    final lower = cat.toLowerCase();
    if (lower.contains('prescription')) return HealthLockerUploadSection.prescriptions;
    if (lower.contains('health record') || lower.contains('clinical') || lower.contains('treatment')) {
      return HealthLockerUploadSection.healthRecords;
    }
    return HealthLockerUploadSection.medicalReports;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _doctorNameController.dispose();
    _hospitalOrLabController.dispose();
    super.dispose();
  }

  String get _sectionLabel {
    switch (_section) {
      case HealthLockerUploadSection.healthRecords:
        return 'Health Records';
      case HealthLockerUploadSection.prescriptions:
        return 'Prescriptions';
      case HealthLockerUploadSection.medicalReports:
        return 'Medical Reports';
    }
  }

  String get _titleFieldLabel {
    switch (_section) {
      case HealthLockerUploadSection.healthRecords:
        return 'Record Title *';
      case HealthLockerUploadSection.prescriptions:
        return 'Prescription Title *';
      case HealthLockerUploadSection.medicalReports:
        return 'Report Name *';
    }
  }

  String get _titleFieldHint {
    switch (_section) {
      case HealthLockerUploadSection.healthRecords:
        return 'e.g., Annual Wellness Summary';
      case HealthLockerUploadSection.prescriptions:
        return 'e.g., Cardiology Medication Rx';
      case HealthLockerUploadSection.medicalReports:
        return 'e.g., Complete Blood Count (CBC) Report';
    }
  }

  String get _dateFieldLabel {
    switch (_section) {
      case HealthLockerUploadSection.healthRecords:
        return 'Record Date (Optional)';
      case HealthLockerUploadSection.prescriptions:
        return 'Prescription Date (Optional)';
      case HealthLockerUploadSection.medicalReports:
        return 'Report Date (Optional)';
    }
  }

  String _formatDateIso(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  String _formatDatePretty(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${dt.day} ${months[dt.month - 1]}, ${dt.year}';
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _recordDate ?? now,
      firstDate: DateTime(now.year - 25),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (picked != null && mounted) {
      setState(() => _recordDate = picked);
    }
  }

  Future<void> _captureFromCamera({int? replaceIndex}) async {
    if (_isCapturing || _isSubmitting) return;
    setState(() {
      _isCapturing = true;
      _errorMessage = null;
      _cameraPermissionDenied = false;
    });

    final result = await RecordFileHelper.capturePhotoFromCamera(
      useFrontCamera: _useFrontCamera,
    );

    if (!mounted) return;
    setState(() => _isCapturing = false);

    if (result.cancelled) return;

    if (!result.isSuccess || result.file == null) {
      setState(() {
        _cameraPermissionDenied = result.permissionDenied;
        _errorMessage = result.errorMessage ??
            'Could not capture photo from camera. Please try Upload from Gallery / Files.';
      });
      return;
    }

    final captured = result.file!;
    final validationErr = RecordFileHelper.validatePickedFile(captured);
    if (validationErr != null) {
      setState(() => _errorMessage = validationErr);
      return;
    }

    // Open Capture Preview dialog with Retake / Rotate / Crop / Use Photo controls
    final reviewed = await _showCapturedPhotoReviewDialog(captured);
    if (!mounted || reviewed == null) return;

    if (reviewed.retakeRequested) {
      await _captureFromCamera(replaceIndex: replaceIndex);
      return;
    }

    final finalFile = reviewed.file;
    if (finalFile == null) return;

    setState(() {
      _hasCameraCapturedPages = true;
      if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < _pages.length) {
        _pages[replaceIndex] = finalFile;
      } else {
        _pages.add(finalFile);
      }
      if (_titleController.text.trim().isEmpty) {
        _titleController.text = '$_selectedCategory ${_formatDateIso(DateTime.now())}';
      }
    });
  }

  Future<void> _pickFromGalleryOrFiles() async {
    if (_isCapturing || _isSubmitting) return;
    setState(() {
      _errorMessage = null;
      _cameraPermissionDenied = false;
    });

    final pickedFiles = await RecordFileHelper.pickMultipleRecordFiles();
    if (!mounted || pickedFiles.isEmpty) return;

    for (final file in pickedFiles) {
      final validationError = RecordFileHelper.validatePickedFile(file);
      if (validationError != null) {
        setState(() => _errorMessage = validationError);
        return;
      }
    }

    setState(() {
      _pages.addAll(pickedFiles);
      if (_titleController.text.trim().isEmpty) {
        final first = pickedFiles.first.name;
        final dot = first.lastIndexOf('.');
        _titleController.text = dot > 0 ? first.substring(0, dot) : first;
      }
    });
  }

  Future<_PhotoReviewOutcome?> _showCapturedPhotoReviewDialog(PickedRecordFile initialFile) async {
    PickedRecordFile workingFile = initialFile;
    bool isProcessing = false;
    bool croppedApplied = false;

    return showDialog<_PhotoReviewOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> applyRotate(int quarterTurns) async {
              if (isProcessing) return;
              setDialogState(() => isProcessing = true);
              try {
                final rotatedBytes = await DocumentCaptureProcessor.rotateImageBytes(
                  workingFile.bytes,
                  quarterTurns: quarterTurns,
                );
                if (!ctx.mounted) return;
                setDialogState(() {
                  workingFile = workingFile.copyWith(
                    bytes: rotatedBytes,
                    extension: 'PNG',
                    mimeType: 'image/png',
                    name: workingFile.name.replaceAll(RegExp(r'\.[^.]+$'), '.png'),
                  );
                  isProcessing = false;
                });
              } catch (_) {
                if (ctx.mounted) setDialogState(() => isProcessing = false);
              }
            }

            Future<void> applyCrop() async {
              if (isProcessing) return;
              setDialogState(() => isProcessing = true);
              try {
                final croppedBytes = await DocumentCaptureProcessor.cropImageMargins(
                  workingFile.bytes,
                  marginFraction: 0.08,
                );
                if (!ctx.mounted) return;
                setDialogState(() {
                  workingFile = workingFile.copyWith(
                    bytes: croppedBytes,
                    extension: 'PNG',
                    mimeType: 'image/png',
                    name: workingFile.name.replaceAll(RegExp(r'\.[^.]+$'), '.png'),
                  );
                  croppedApplied = true;
                  isProcessing = false;
                });
              } catch (_) {
                if (ctx.mounted) setDialogState(() => isProcessing = false);
              }
            }

            return Dialog(
              key: const Key('camera_photo_preview_dialog'),
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.photo_camera_rounded, color: AppTheme.gsNavy, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(PatientLocaleService().t('review_captured_photo'),
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            onPressed: isProcessing ? null : () => Navigator.of(dialogCtx).pop(null),
                            icon: const Icon(Icons.close_rounded, size: 20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        height: 260,
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            InteractiveViewer(
                              minScale: 1.0,
                              maxScale: 3.5,
                              child: Image.memory(
                                workingFile.bytes,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Center(
                                  child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 42),
                                ),
                              ),
                            ),
                            if (isProcessing)
                              Container(
                                color: Colors.black45,
                                child: const Center(
                                  child: CircularProgressIndicator(color: Colors.white),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Adjust Toolbar: Rotate Left, Rotate Right, Trim Crop
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('preview_rotate_left_btn'),
                            onPressed: isProcessing ? null : () => applyRotate(3),
                            icon: const Icon(Icons.rotate_left_rounded, size: 16),
                            label: Text(PatientLocaleService().t('rotate_left'), style: const TextStyle(fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          OutlinedButton.icon(
                            key: const Key('preview_rotate_right_btn'),
                            onPressed: isProcessing ? null : () => applyRotate(1),
                            icon: const Icon(Icons.rotate_right_rounded, size: 16),
                            label: Text(PatientLocaleService().t('rotate_right'), style: const TextStyle(fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          OutlinedButton.icon(
                            key: const Key('preview_crop_btn'),
                            onPressed: isProcessing ? null : applyCrop,
                            icon: const Icon(Icons.crop_rounded, size: 16),
                            label: Text(
                              croppedApplied ? 'Crop Again' : 'Crop Margins',
                              style: const TextStyle(fontSize: 12),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const Key('camera_preview_retake_btn'),
                              onPressed: isProcessing
                                  ? null
                                  : () => Navigator.of(dialogCtx).pop(const _PhotoReviewOutcome(retakeRequested: true)),
                              icon: const Icon(Icons.replay_rounded, size: 16),
                              label: Text(PatientLocaleService().t('retake'), style: const TextStyle(fontWeight: FontWeight.w700)),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.gsRed,
                                side: const BorderSide(color: AppTheme.gsRed),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton.icon(
                              key: const Key('camera_preview_use_photo_btn'),
                              onPressed: isProcessing
                                  ? null
                                  : () => Navigator.of(dialogCtx).pop(_PhotoReviewOutcome(file: workingFile)),
                              icon: const Icon(Icons.check_rounded, size: 16),
                              label: Text(PatientLocaleService().t('use_photo'), style: const TextStyle(fontWeight: FontWeight.w800)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.gsNavy,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _handleSubmit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final title = _titleController.text.trim();
    final description = _descriptionController.text.trim();
    final doctorName = _doctorNameController.text.trim();
    final hospitalOrLab = _hospitalOrLabController.text.trim();
    final recordDateIso = _recordDate != null ? _formatDateIso(_recordDate!) : '';

    if (title.isEmpty) {
      setState(() => _errorMessage = 'Please enter a title for this document.');
      return;
    }
    if (!_isEdit && _pages.isEmpty) {
      setState(() => _errorMessage = 'Please capture a photo with Camera or upload a file (JPG, PNG, or PDF).');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _uploadProgress = 0.08;
      _errorMessage = null;
    });

    try {
      if (_isEdit) {
        final firstFile = _pages.isNotEmpty ? _pages.first : null;
        final res = await _patientService.updateDentalRecord(
          recordId: (widget.existingRecord!['id'] ?? '').toString(),
          recordName: title,
          category: _selectedCategory,
          description: description,
          newFileBytes: firstFile?.bytes,
          newFileName: firstFile?.name,
          onProgress: (p) {
            if (mounted) setState(() => _uploadProgress = p);
          },
        );
        if (!mounted) return;
        if (res['success'] == true) {
          widget.onSuccess?.call();
          Navigator.of(context).pop(true);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('"$title" updated successfully.'),
              backgroundColor: AppTheme.gsNavy,
            ),
          );
        } else {
          setState(() {
            _isSubmitting = false;
            _errorMessage = (res['message'] ?? 'Failed to update record.').toString();
          });
        }
        return;
      }

      final allAreImages = _pages.isNotEmpty && _pages.every((p) => p.isImage);
      final shouldCombineIntoPdf = allAreImages && _pages.length > 1 && _combinePagesAsPdf;

      if (shouldCombineIntoPdf) {
        // Combine multiple captured/selected pages into one multi-page PDF document
        setState(() => _uploadProgress = 0.15);
        final pdfBytes = await DocumentCaptureProcessor.combineImagesToPdf(
          _pages,
          documentTitle: title,
        );
        if (pdfBytes.length > RecordFileHelper.maxFileSizeBytes) {
          if (mounted) {
            setState(() {
              _isSubmitting = false;
              _errorMessage = 'Combined multi-page PDF exceeds the 20 MB limit. Try fewer pages.';
            });
          }
          return;
        }
        final safeSlug = title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
        final pdfName = '${safeSlug}_${_pages.length}pages.pdf';

        final res = await _patientService.uploadDentalRecord(
          recordName: title,
          category: _selectedCategory,
          description: description,
          doctorName: doctorName,
          hospitalOrLabName: hospitalOrLab,
          recordDate: recordDateIso,
          captureSource: _hasCameraCapturedPages ? 'camera_multipage_pdf' : 'file_multipage_pdf',
          pageCount: _pages.length,
          fileBytes: pdfBytes,
          fileName: pdfName,
          fileType: 'PDF',
          mimeType: 'application/pdf',
          onProgress: (p) {
            if (mounted) setState(() => _uploadProgress = p);
          },
        );

        if (!mounted) return;
        if (res['success'] == true) {
          widget.onSuccess?.call();
          Navigator.of(context).pop(true);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('"$title" (${_pages.length} pages combined to PDF) uploaded securely.'),
              backgroundColor: AppTheme.gsNavy,
            ),
          );
        } else {
          setState(() {
            _isSubmitting = false;
            _errorMessage = (res['message'] ?? 'Failed to upload multi-page document.').toString();
          });
        }
        return;
      }

      // Single file OR multiple separate documents upload
      int uploadedCount = 0;
      for (int i = 0; i < _pages.length; i++) {
        final file = _pages[i];
        final itemTitle = _pages.length == 1 ? title : '$title (Part ${i + 1})';
        final res = await _patientService.uploadDentalRecord(
          recordName: itemTitle,
          category: _selectedCategory,
          description: description,
          doctorName: doctorName,
          hospitalOrLabName: hospitalOrLab,
          recordDate: recordDateIso,
          captureSource: _hasCameraCapturedPages ? 'camera' : 'file_upload',
          pageCount: 1,
          fileBytes: file.bytes,
          fileName: file.name,
          fileType: file.extension,
          mimeType: file.mimeType,
          onProgress: (p) {
            if (mounted) {
              setState(() => _uploadProgress = (i + p) / _pages.length);
            }
          },
        );
        if (res['success'] != true) {
          if (mounted) {
            setState(() {
              _isSubmitting = false;
              _errorMessage = (res['message'] ?? 'Upload failed for ${file.name}.').toString();
            });
          }
          return;
        }
        uploadedCount += 1;
      }

      if (!mounted) return;
      widget.onSuccess?.call();
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uploadedCount > 1
                ? '$uploadedCount documents uploaded securely to $_sectionLabel.'
                : '"$title" uploaded securely to $_sectionLabel.',
          ),
          backgroundColor: AppTheme.gsNavy,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Upload failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final allAreImages = _pages.isNotEmpty && _pages.every((p) => p.isImage);
    final sectionCats = _sectionCategories[_section]!;

    return PatientLocaleScope(
      child: Builder(
        builder: (context) {
          final l10n = context.pl10n;
          return Container(
        key: const Key('health_locker_upload_sheet'),
        constraints: BoxConstraints(maxHeight: responsiveSheetMaxHeight(context, factor: 0.92)),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          18,
          16,
          18,
          responsiveSheetBottomPadding(context, extra: 20),
        ),
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Top header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.gsNavy.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _isEdit ? Icons.edit_document : Icons.document_scanner_rounded,
                      color: AppTheme.gsNavy,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isEdit ? l10n.t('save_changes') : l10n.t('upload_document'),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textDark,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const Text(
                          'JPG, JPEG, PNG, PDF (Max 20 MB)',
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textMedium),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('locker_upload_close_btn'),
                    onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 3 Health Locker Section Selector Pills
              Row(
                children: [
                  _buildSectionChip(
                    key: const Key('upload_section_health_records'),
                    label: l10n.t('health_records'),
                    section: HealthLockerUploadSection.healthRecords,
                  ),
                  const SizedBox(width: 6),
                  _buildSectionChip(
                    key: const Key('upload_section_prescriptions'),
                    label: l10n.t('prescriptions'),
                    section: HealthLockerUploadSection.prescriptions,
                  ),
                  const SizedBox(width: 6),
                  _buildSectionChip(
                    key: const Key('upload_section_medical_reports'),
                    label: l10n.t('medical_reports'),
                    section: HealthLockerUploadSection.medicalReports,
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Error / Permission Denied Banner
              if (_errorMessage != null) ...[
                Container(
                  key: const Key('locker_upload_error_banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: const Color(0x14FE3434),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x40FE3434)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.gsRed,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_cameraPermissionDenied) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            key: const Key('permission_denied_fallback_upload_btn'),
                            onPressed: _isSubmitting ? null : _pickFromGalleryOrFiles,
                            icon: const Icon(Icons.upload_file_rounded, size: 15),
                            label: Text(PatientLocaleService().t('use_gallery_instead'), style: const TextStyle(fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              side: const BorderSide(color: AppTheme.gsNavy),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],

              if (!_isEdit) ...[
                // TWO SEPARATE UPLOAD OPTIONS: 1. Take Photo / Use Camera | 2. Upload from Gallery / Files
                Text(PatientLocaleService().t('choose_upload_method'),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        key: const Key('locker_option_take_photo'),
                        onTap: (_isCapturing || _isSubmitting) ? null : () => _captureFromCamera(),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
                          decoration: BoxDecoration(
                            color: AppTheme.gsNavy.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.3), width: 1.3),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: AppTheme.gsNavy,
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: _isCapturing
                                    ? const Padding(
                                        padding: EdgeInsets.all(10),
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 20),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Take Photo /\nUse Camera',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.gsNavy,
                                  height: 1.25,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        key: const Key('locker_option_upload_files'),
                        onTap: (_isCapturing || _isSubmitting) ? null : _pickFromGalleryOrFiles,
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFCBD5E1), width: 1.3),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: AppTheme.gsNavy.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: const Icon(Icons.upload_file_rounded, color: AppTheme.gsNavy, size: 20),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Upload from\nGallery / Files',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.textDark,
                                  height: 1.25,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Front / Rear Camera Switcher
                Row(
                  children: [
                    const Icon(Icons.cameraswitch_outlined, size: 15, color: Color(0xFF64748B)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(PatientLocaleService().t('preferred_camera_lens'),
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ChoiceChip(
                      key: const Key('camera_lens_rear_chip'),
                      label: Text(PatientLocaleService().t('rear_camera'), style: const TextStyle(fontSize: 11.5)),
                      selected: !_useFrontCamera,
                      onSelected: _isSubmitting ? null : (_) => setState(() => _useFrontCamera = false),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      key: const Key('camera_lens_front_chip'),
                      label: Text(PatientLocaleService().t('front_camera'), style: const TextStyle(fontSize: 11.5)),
                      selected: _useFrontCamera,
                      onSelected: _isSubmitting ? null : (_) => setState(() => _useFrontCamera = true),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],

              // Captured / Selected Pages Preview Strip
              if (_pages.isNotEmpty) ...[
                Container(
                  key: const Key('locker_pages_preview_section'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Selected Pages / Documents (${_pages.length})',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.textDark,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('locker_add_another_page_btn'),
                            onPressed: (_isCapturing || _isSubmitting) ? null : () => _captureFromCamera(),
                            icon: const Icon(Icons.add_a_photo_outlined, size: 15),
                            label: Text(PatientLocaleService().t('add_page'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 116,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _pages.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 10),
                          itemBuilder: (ctx, idx) {
                            final page = _pages[idx];
                            return Container(
                              key: Key('locker_page_tile_$idx'),
                              width: 96,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFCBD5E1)),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                children: [
                                  Expanded(
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        InkWell(
                                          onTap: (!page.isImage || _isSubmitting)
                                              ? null
                                              : () async {
                                                  final reviewed = await _showCapturedPhotoReviewDialog(page);
                                                  if (!mounted || reviewed == null) return;
                                                  if (reviewed.retakeRequested) {
                                                    await _captureFromCamera(replaceIndex: idx);
                                                  } else if (reviewed.file != null) {
                                                    setState(() => _pages[idx] = reviewed.file!);
                                                  }
                                                },
                                          child: page.isImage
                                              ? Image.memory(
                                                  page.bytes,
                                                  fit: BoxFit.cover,
                                                  errorBuilder: (_, __, ___) => const Icon(Icons.image_outlined),
                                                )
                                              : const Center(
                                                  child: Icon(Icons.picture_as_pdf_rounded, color: AppTheme.gsRed, size: 32),
                                                ),
                                        ),
                                        Positioned(
                                          top: 3,
                                          right: 3,
                                          child: GestureDetector(
                                            key: Key('locker_remove_page_btn_$idx'),
                                            onTap: _isSubmitting ? null : () => setState(() => _pages.removeAt(idx)),
                                            child: Container(
                                              padding: const EdgeInsets.all(2),
                                              decoration: const BoxDecoration(
                                                color: Colors.black54,
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(Icons.close_rounded, color: Colors.white, size: 13),
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          bottom: 3,
                                          left: 3,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                            decoration: BoxDecoration(
                                              color: Colors.black54,
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              'P${idx + 1}',
                                              style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.bold),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    width: double.infinity,
                                    color: const Color(0xFFF1F5F9),
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                                    child: Text(
                                      page.formattedSize,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      if (allAreImages && _pages.length > 1) ...[
                        const SizedBox(height: 6),
                        Material(
                          type: MaterialType.transparency,
                          child: SwitchListTile(
                            key: const Key('locker_combine_pdf_switch'),
                            value: _combinePagesAsPdf,
                            onChanged: _isSubmitting ? null : (v) => setState(() => _combinePagesAsPdf = v),
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: Text(
                              'Combine ${_pages.length} pages into a single PDF',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                            ),
                            subtitle: const Text(
                              'Recommended for multi-page prescriptions & lab reports',
                              style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // Category-Specific Form Fields
              _fieldLabel(_titleFieldLabel),
              TextField(
                key: const Key('record_name_field'),
                controller: _titleController,
                enabled: !_isSubmitting,
                decoration: _inputDecoration(hint: _titleFieldHint),
              ),
              const SizedBox(height: 12),

              if (sectionCats.length > 1) ...[
                _fieldLabel('Document Sub-Category'),
                DropdownButtonFormField<String>(
                  key: const Key('record_category_dropdown'),
                  initialValue: sectionCats.contains(_selectedCategory) ? _selectedCategory : sectionCats.first,
                  items: sectionCats
                      .map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 13))))
                      .toList(),
                  onChanged: _isSubmitting
                      ? null
                      : (v) {
                          if (v != null) setState(() => _selectedCategory = v);
                        },
                  decoration: _inputDecoration(hint: ''),
                ),
                const SizedBox(height: 12),
              ],

              if (_section == HealthLockerUploadSection.prescriptions) ...[
                _fieldLabel('Doctor Name (Optional)'),
                TextField(
                  key: const Key('record_doctor_name_field'),
                  controller: _doctorNameController,
                  enabled: !_isSubmitting,
                  decoration: _inputDecoration(hint: 'e.g., Dr. Kavitha Narayanan'),
                ),
                const SizedBox(height: 12),
              ],

              if (_section == HealthLockerUploadSection.medicalReports) ...[
                _fieldLabel('Hospital / Lab Name (Optional)'),
                TextField(
                  key: const Key('record_hospital_lab_field'),
                  controller: _hospitalOrLabController,
                  enabled: !_isSubmitting,
                  decoration: _inputDecoration(hint: 'e.g., Apollo Diagnostics'),
                ),
                const SizedBox(height: 12),
              ],

              // Record / Prescription / Report Date Picker
              _fieldLabel(_dateFieldLabel),
              InkWell(
                key: const Key('record_date_picker_field'),
                onTap: _isSubmitting ? null : _pickDate,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.calendar_today_outlined, size: 16, color: AppTheme.gsNavy),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _recordDate != null ? _formatDatePretty(_recordDate!) : 'Select date (optional)',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: _recordDate != null ? FontWeight.w600 : FontWeight.w400,
                            color: _recordDate != null ? AppTheme.textDark : const Color(0xFF94A3B8),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (_recordDate != null)
                        GestureDetector(
                          onTap: _isSubmitting ? null : () => setState(() => _recordDate = null),
                          child: const Icon(Icons.clear_rounded, size: 16, color: Color(0xFF64748B)),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              _fieldLabel('Description / Notes (Optional)'),
              TextField(
                key: const Key('record_description_field'),
                controller: _descriptionController,
                enabled: !_isSubmitting,
                maxLines: 2,
                decoration: _inputDecoration(hint: 'Add symptoms, dosage notes, or context...'),
              ),
              const SizedBox(height: 16),

              // Upload Progress Bar
              if (_isSubmitting) ...[
                LinearProgressIndicator(
                  key: const Key('locker_upload_progress_bar'),
                  value: _uploadProgress.clamp(0.05, 1.0),
                  backgroundColor: const Color(0xFFE2E8F0),
                  color: AppTheme.gsNavy,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(6),
                ),
                const SizedBox(height: 6),
                Text(
                  'Uploading securely... ${(_uploadProgress * 100).round().clamp(5, 100)}%',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.gsNavy),
                ),
                const SizedBox(height: 12),
              ],

              // Upload & Cancel Actions
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('locker_upload_cancel_btn'),
                      onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.textDark,
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: Text(l10n.t('cancel'), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      key: const Key('locker_upload_submit_btn'),
                      onPressed: _isSubmitting ? null : _handleSubmit,
                      icon: _isSubmitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.cloud_upload_rounded, size: 18),
                      label: Text(
                        _isSubmitting
                            ? l10n.t('uploading')
                            : (_isEdit ? l10n.t('save_changes') : l10n.t('upload_document')),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
        },
      ),
    );
  }

  Widget _buildSectionChip({
    required Key key,
    required String label,
    required HealthLockerUploadSection section,
  }) {
    final selected = _section == section;
    return Expanded(
      child: InkWell(
        key: key,
        onTap: _isSubmitting
            ? null
            : () {
                setState(() {
                  _section = section;
                  _selectedCategory = _sectionCategories[section]!.first;
                });
              },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppTheme.gsNavy : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : AppTheme.textDark,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  Widget _fieldLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        label,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textDark),
      ),
    );
  }

  InputDecoration _inputDecoration({required String hint}) {
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.4),
      ),
    );
  }
}

class _PhotoReviewOutcome {
  final PickedRecordFile? file;
  final bool retakeRequested;

  const _PhotoReviewOutcome({
    this.file,
    this.retakeRequested = false,
  });
}
