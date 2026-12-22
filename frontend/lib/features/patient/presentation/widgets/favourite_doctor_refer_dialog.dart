import 'package:flutter/material.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/models/referral_model.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/record_file_helper.dart';
import 'referred_patients_sheet.dart';

/// Scrollable Refer a Friend dialog launched directly from a Favourite Doctor card.
/// Automatically preselects & associates the selected favourite doctor and specialization.
class FavouriteDoctorReferDialog extends StatefulWidget {
  final DoctorModel favouriteDoctor;
  final VoidCallback? onReferralSubmitted;

  const FavouriteDoctorReferDialog({
    super.key,
    required this.favouriteDoctor,
    this.onReferralSubmitted,
  });

  static Future<void> show(
    BuildContext context, {
    required DoctorModel favouriteDoctor,
    VoidCallback? onReferralSubmitted,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => FavouriteDoctorReferDialog(
        favouriteDoctor: favouriteDoctor,
        onReferralSubmitted: onReferralSubmitted,
      ),
    );
  }

  /// Optional test hooks for deterministic Gallery / Camera / PDF attachment testing.
  @visibleForTesting
  static Future<List<PickedRecordFile>> Function()? debugPickGalleryOverride;
  @visibleForTesting
  static Future<PickedRecordFile?> Function()? debugPickCameraOverride;
  @visibleForTesting
  static Future<PickedRecordFile?> Function()? debugPickPdfOverride;

  @override
  State<FavouriteDoctorReferDialog> createState() => _FavouriteDoctorReferDialogState();
}

class _FavouriteDoctorReferDialogState extends State<FavouriteDoctorReferDialog> {
  final PatientProblemService _patientService = PatientProblemService();
  final _formKey = GlobalKey<FormState>();

  final _friendNameController = TextEditingController();
  final _friendMobileController = TextEditingController();
  final _friendEmailController = TextEditingController();
  final _messageController = TextEditingController();

  bool _isSubmitting = false;
  String? _errorMessage;
  PatientReferral? _createdReferral;
  String? _createdReferralId;

  // Medical Attachments (Optional, max 5 total across Gallery, Camera & PDF)
  static const int _maxAttachments = 5;
  static const Set<String> _allowedImageExtensions = {'jpg', 'jpeg', 'png'};
  final ImagePicker _imagePicker = ImagePicker();
  final List<PickedRecordFile> _attachments = [];
  String? _attachmentError;

  // Safe retry state: if referral creation succeeds but an attachment upload fails,
  // retry reuses `_pendingReferralDbId` without creating a duplicate referral.
  String? _pendingReferralDbId;
  String? _pendingDisplayReferralId;
  PatientReferral? _pendingCreatedReferral;
  final Set<String> _uploadedAttachmentFingerprints = {};
  bool _hasPendingUploadRetry = false;

  @override
  void dispose() {
    _friendNameController.dispose();
    _friendMobileController.dispose();
    _friendEmailController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  String get _formattedDoctorName {
    final raw = widget.favouriteDoctor.name.trim();
    if (raw.isEmpty) return 'Selected Doctor';
    if (raw.toLowerCase().startsWith('dr.') || raw.toLowerCase().startsWith('dr ')) {
      return raw;
    }
    return 'Dr. $raw';
  }

  String get _doctorSpecialization {
    final spec = widget.favouriteDoctor.specialty.trim();
    return spec.isNotEmpty ? spec : 'General Consultation';
  }

  String get _clinicLocationLine {
    final doc = widget.favouriteDoctor;
    final parts = <String>[
      if (doc.clinicAddress.trim().isNotEmpty) doc.clinicAddress.trim(),
      if (doc.city.trim().isNotEmpty && !doc.clinicAddress.toLowerCase().contains(doc.city.trim().toLowerCase()))
        doc.city.trim(),
      if (doc.state.trim().isNotEmpty && !doc.clinicAddress.toLowerCase().contains(doc.state.trim().toLowerCase()))
        doc.state.trim(),
      if (doc.pincode.trim().isNotEmpty && !doc.clinicAddress.contains(doc.pincode.trim())) doc.pincode.trim(),
    ];
    return parts.join(', ');
  }

  String? _validateName(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) {
      return 'Friend\'s full name is required';
    }
    if (trimmed.length < 2) {
      return 'Please enter at least 2 characters';
    }
    return null;
  }

  String? _validateMobile(String? value) {
    final raw = (value ?? '').trim();
    if (raw.isEmpty) {
      return 'Friend\'s mobile number is required';
    }
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    final last10 = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
    if (digits.length < 10 || digits.length > 13 || !RegExp(r'^[6-9]\d{9}$').hasMatch(last10)) {
      return 'Enter a valid 10-digit mobile number';
    }
    return null;
  }

  String? _validateEmail(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) return null; // Optional
    final emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');
    if (!emailRegex.hasMatch(trimmed)) {
      return 'Enter a valid email address';
    }
    return null;
  }

  String _attachmentFingerprint(PickedRecordFile file) =>
      '${file.name.trim().toLowerCase()}|${file.sizeBytes}|${file.extension.toLowerCase()}';

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  void _setAttachmentError(String message) {
    if (!mounted) return;
    setState(() => _attachmentError = message);
  }

  bool _tryAddAttachment(PickedRecordFile file, {required bool expectPdf}) {
    if (_attachments.length >= _maxAttachments) {
      _setAttachmentError('Maximum $_maxAttachments attachments allowed per referral.');
      return false;
    }
    final ext = file.extension.trim().toLowerCase().replaceAll('.', '');
    if (expectPdf) {
      if (ext != 'pdf') {
        _setAttachmentError('Only PDF files are supported for the PDF button.');
        return false;
      }
    } else if (!_allowedImageExtensions.contains(ext)) {
      _setAttachmentError('Unsupported image format (${file.name}). Please select JPG, JPEG, or PNG.');
      return false;
    }
    if (file.sizeBytes <= 0 || file.bytes.isEmpty) {
      _setAttachmentError('Selected file "${file.name}" is empty.');
      return false;
    }
    if (file.sizeBytes > RecordFileHelper.maxFileSizeBytes) {
      _setAttachmentError('"${file.name}" exceeds the 20 MB maximum file size limit.');
      return false;
    }
    final fp = _attachmentFingerprint(file);
    if (_attachments.any((a) => _attachmentFingerprint(a) == fp)) {
      _setAttachmentError('"${file.name}" is already attached.');
      return false;
    }
    setState(() {
      _attachmentError = null;
      _attachments.add(file);
    });
    return true;
  }

  Future<void> _pickFromGallery() async {
    if (_isSubmitting) return;
    if (_attachments.length >= _maxAttachments) {
      _setAttachmentError('Maximum $_maxAttachments attachments allowed per referral.');
      return;
    }
    try {
      final override = FavouriteDoctorReferDialog.debugPickGalleryOverride;
      if (override != null) {
        final picked = await override();
        if (!mounted) return;
        for (final f in picked) {
          if (_attachments.length >= _maxAttachments) {
            _setAttachmentError('Maximum $_maxAttachments attachments allowed per referral.');
            break;
          }
          _tryAddAttachment(f, expectPdf: false);
        }
        return;
      }

      final remaining = _maxAttachments - _attachments.length;
      if (remaining > 1) {
        try {
          final images = await _imagePicker.pickMultiImage(
            imageQuality: 85,
            maxWidth: 1600,
          );
          if (images.isNotEmpty) {
            for (final img in images.take(remaining)) {
              await _processAndAddXFile(img);
            }
            if (images.length > remaining) {
              _setAttachmentError('Maximum $_maxAttachments attachments allowed. Extra files were skipped.');
            }
            return;
          }
        } catch (_) {
          // Fall back to single image picker on platforms without multi-image support.
        }
      }

      final single = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (single != null) {
        await _processAndAddXFile(single);
      }
    } catch (e) {
      _setAttachmentError('Unable to select image from gallery: $e');
    }
  }

  Future<void> _pickFromCamera() async {
    if (_isSubmitting) return;
    if (_attachments.length >= _maxAttachments) {
      _setAttachmentError('Maximum $_maxAttachments attachments allowed per referral.');
      return;
    }
    try {
      final override = FavouriteDoctorReferDialog.debugPickCameraOverride;
      if (override != null) {
        final picked = await override();
        if (!mounted || picked == null) return;
        _tryAddAttachment(picked, expectPdf: false);
        return;
      }

      final photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (photo != null) {
        await _processAndAddXFile(photo);
      }
    } catch (e) {
      _setAttachmentError('Unable to capture photo with camera. Please check camera permission.');
    }
  }

  Future<void> _pickPdf() async {
    if (_isSubmitting) return;
    if (_attachments.length >= _maxAttachments) {
      _setAttachmentError('Maximum $_maxAttachments attachments allowed per referral.');
      return;
    }
    try {
      final override = FavouriteDoctorReferDialog.debugPickPdfOverride;
      if (override != null) {
        final picked = await override();
        if (!mounted || picked == null) return;
        _tryAddAttachment(picked, expectPdf: true);
        return;
      }

      final file = await RecordFileHelper.pickRecordFile();
      if (!mounted || file == null) return;
      final validationError = RecordFileHelper.validatePickedFile(file);
      if (validationError != null) {
        _setAttachmentError(validationError);
        return;
      }
      _tryAddAttachment(file, expectPdf: true);
    } catch (e) {
      _setAttachmentError('Unable to select PDF document: $e');
    }
  }

  Future<void> _processAndAddXFile(XFile xfile) async {
    final bytes = await xfile.readAsBytes();
    if (!mounted) return;
    final name = xfile.name.trim().isNotEmpty
        ? xfile.name.trim()
        : 'photo_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final rawExt = RecordFileHelper.extractExtension(name, mimeType: xfile.mimeType);
    final ext = rawExt.isNotEmpty ? rawExt : 'JPG';
    final picked = PickedRecordFile(
      name: name,
      extension: ext,
      mimeType: xfile.mimeType ?? (ext.toLowerCase() == 'png' ? 'image/png' : 'image/jpeg'),
      sizeBytes: bytes.length,
      bytes: bytes,
    );
    _tryAddAttachment(picked, expectPdf: false);
  }

  void _removeAttachment(int index) {
    if (_isSubmitting) return;
    if (index < 0 || index >= _attachments.length) return;
    setState(() {
      _attachments.removeAt(index);
      _attachmentError = null;
    });
  }

  bool get _isDoctorUnavailable =>
      !widget.favouriteDoctor.isAvailable || !widget.favouriteDoctor.isPubliclyEligible;

  List<String> get _doctorClinicNames {
    final resolved = widget.favouriteDoctor
        .resolveAssociatedClinicContacts(_patientService.allClinics);
    final seen = <String>{};
    final names = <String>[];
    for (final entry in resolved) {
      final n = (entry['clinicName'] ?? '').trim();
      if (n.isNotEmpty && seen.add(n.toLowerCase())) {
        names.add(n);
      }
    }
    return names;
  }

  Future<void> _submitReferral() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_isSubmitting) return;
    if (_isDoctorUnavailable) {
      setState(() {
        _errorMessage = 'Selected doctor is currently unavailable for referrals.';
      });
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    final doc = widget.favouriteDoctor;
    final friendName = _friendNameController.text.trim();
    final digits = _friendMobileController.text.replaceAll(RegExp(r'[^0-9]'), '');
    final friendMobile = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
    final friendEmail = _friendEmailController.text.trim();
    final message = _messageController.text.trim();
    final targetDocId = doc.id.trim().isNotEmpty ? doc.id.trim() : doc.userId.trim();

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _attachmentError = null;
    });

    try {
      // Step 1: Create the referral ONLY if not already created during an earlier attempt
      if (_pendingReferralDbId == null) {
        final resolvedCity = doc.city.trim().isNotEmpty
            ? doc.city.trim()
            : (_patientService.currentPatient.city.trim().isNotEmpty
                ? _patientService.currentPatient.city.trim()
                : 'Not specified');
        final resolvedPincode = doc.pincode.trim().isNotEmpty
            ? doc.pincode.trim()
            : (_patientService.currentPatient.pincode.trim().isNotEmpty
                ? _patientService.currentPatient.pincode.trim()
                : '000000');
        final resolvedLocation = _clinicLocationLine.isNotEmpty ? _clinicLocationLine : resolvedCity;

        final res = await _patientService.submitPatientReferral(
          referredPatientName: friendName,
          referredPatientMobile: friendMobile,
          referredPatientEmail: friendEmail,
          referredPatientAge: 'Not specified',
          referredPatientGender: 'Not specified',
          referredPatientCity: resolvedCity,
          referredPatientPincode: resolvedPincode,
          referredPatientLocation: resolvedLocation,
          requiredSpecialist: _doctorSpecialization,
          clinicalComplaint: message.isNotEmpty
              ? message
              : 'Friend referral consultation with $_formattedDoctorName',
          doctorId: targetDocId,
          doctorName: _formattedDoctorName,
          doctorClinicName: doc.clinicName.trim(),
          doctorLocation: resolvedLocation,
          doctorCity: doc.city.trim(),
          doctorPincode: doc.pincode.trim(),
          doctorPhone: doc.phone.trim(),
          isFriendReferral: true,
          autoCreateReferredPatient: false,
        );

        if (!mounted) return;
        if (res['success'] != true) {
          setState(() {
            _isSubmitting = false;
            _errorMessage = res['message']?.toString() ?? 'Could not submit referral. Please try again.';
          });
          return;
        }

        PatientReferral? parsed;
        if (res['referral'] is Map) {
          parsed = PatientReferral.fromJson(Map<String, dynamic>.from(res['referral'] as Map));
        }
        final dbId = (parsed?.id.trim().isNotEmpty == true)
            ? parsed!.id.trim()
            : (res['referralId']?.toString().trim() ?? '');
        final displayId = parsed?.displayReferralId ??
            res['referralId']?.toString() ??
            'REF-${DateTime.now().millisecondsSinceEpoch}';

        _pendingCreatedReferral = parsed;
        _pendingReferralDbId = dbId.isNotEmpty ? dbId : displayId;
        _pendingDisplayReferralId = displayId;
      }

      // Step 2: Upload any pending medical attachments and associate them with `_pendingReferralDbId`
      if (_attachments.isNotEmpty) {
        final patientId = _patientService.currentPatient.id.trim().isNotEmpty
            ? _patientService.currentPatient.id.trim()
            : 'patient_${DateTime.now().millisecondsSinceEpoch}';
        final failedNames = <String>[];

        for (final att in _attachments) {
          final fp = _attachmentFingerprint(att);
          if (_uploadedAttachmentFingerprints.contains(fp)) continue;

          try {
            final uploadRes = await ApiService().uploadPatientDentalRecord(
              patientId: patientId,
              patientName: friendName,
              title: 'Referral Document: ${att.name}',
              category: att.isPdf ? 'Medical Report' : 'X-Ray / Scan',
              description:
                  'Attachment for referral (${_pendingDisplayReferralId ?? _pendingReferralDbId}) to $_formattedDoctorName.${message.isNotEmpty ? ' Note: $message' : ''}',
              doctorId: targetDocId,
              doctorName: _formattedDoctorName,
              referralId: _pendingReferralDbId!,
              hospitalOrLabName: doc.clinicName.trim(),
              fileName: att.name,
              fileType: att.extension,
              fileSize: att.sizeBytes,
              fileBytes: att.bytes,
              mimeType: att.mimeType,
            );
            if (uploadRes['success'] == true) {
              _uploadedAttachmentFingerprints.add(fp);
            } else {
              failedNames.add(att.name);
            }
          } catch (_) {
            failedNames.add(att.name);
          }
        }

        if (!mounted) return;
        if (failedNames.isNotEmpty) {
          setState(() {
            _isSubmitting = false;
            _hasPendingUploadRetry = true;
            _errorMessage =
                'Referral saved (${_pendingDisplayReferralId ?? ''}), but ${failedNames.length} attachment(s) failed to upload (${failedNames.join(', ')}). Tap "Retry Upload" to upload without creating a duplicate referral.';
          });
          return;
        }
      }

      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _hasPendingUploadRetry = false;
        _createdReferral = _pendingCreatedReferral;
        _createdReferralId = _pendingDisplayReferralId;
      });
      widget.onReferralSubmitted?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Unable to submit referral: $e';
      });
    }
  }

  Widget _buildDoctorAvatar() {
    final doc = widget.favouriteDoctor;
    final clean = doc.name.replaceAll('Dr.', '').replaceAll('Dr ', '').trim();
    final initial = clean.isNotEmpty ? clean[0].toUpperCase() : 'D';
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.gsNavy.withValues(alpha: 0.1),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: (doc.photoBytes != null && doc.photoBytes!.isNotEmpty)
          ? Image.memory(doc.photoBytes!, width: 44, height: 44, fit: BoxFit.cover)
          : (doc.profileImageUrl != null && doc.profileImageUrl!.trim().isNotEmpty)
              ? GsCachedNetworkImage(
                  imageUrl: doc.profileImageUrl!.trim(),
                  width: 44,
                  height: 44,
                  fit: BoxFit.cover,
                  errorWidget: Text(
                    initial,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppTheme.gsNavy, fontSize: 16),
                  ),
                )
              : Text(
                  initial,
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppTheme.gsNavy, fontSize: 16),
                ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final dialogWidth = screenWidth > 520 ? 460.0 : screenWidth - 28;

    return PatientLocaleScope(
      child: Builder(
        builder: (context) => Dialog(
      key: const Key('favourite_doctor_refer_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SizedBox(
        width: dialogWidth,
        child: _createdReferralId != null ? _buildSuccessView() : _buildFormView(),
      ),
    ),
      ),
    );
  }

  Widget _buildFormView() {
    final l10n = PatientLocaleService();
    final doc = widget.favouriteDoctor;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 12, 14),
          decoration: const BoxDecoration(
            color: AppTheme.gsNavy,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.person_add_alt_1_rounded, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.t('refer_a_friend'),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.t('refer_friend_subtitle'),
                      style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('refer_dialog_close_btn'),
                onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                tooltip: l10n.t('close'),
              ),
            ],
          ),
        ),

        // Scrollable form body
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Preselected Favourite Doctor Banner
                  Container(
                    key: const Key('refer_dialog_preselected_doctor_card'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        _buildDoctorAvatar(),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _formattedDoctorName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                  color: AppTheme.textDark,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  _doctorSpecialization,
                                  if (doc.qualification.trim().isNotEmpty) doc.qualification.trim(),
                                  if (doc.experienceYears > 0) '${doc.experienceYears} yrs exp',
                                ].join(' • '),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.primaryBlue,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (_doctorClinicNames.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    _doctorClinicNames.join(', '),
                                    if (_clinicLocationLine.isNotEmpty) _clinicLocationLine,
                                  ].join(' • '),
                                  style: const TextStyle(fontSize: 11, color: AppTheme.textMedium),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ] else ...[
                                const SizedBox(height: 2),
                                const Text(
                                  'Clinic information not available',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontStyle: FontStyle.italic,
                                    color: AppTheme.textMedium,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.favorite_rounded, color: AppTheme.gsRed, size: 18),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  if (_isDoctorUnavailable) ...[
                    Container(
                      key: const Key('refer_dialog_unavailable_banner'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(11),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: const Color(0x14FE3434),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0x40FE3434)),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'This doctor is currently unavailable for referrals. Please close this dialog and choose another doctor.',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.gsRed,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  if (_errorMessage != null) ...[
                    Container(
                      key: const Key('refer_dialog_error_banner'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(11),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: const Color(0x14FE3434),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0x40FE3434)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.gsRed,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Friend's Full Name
                  _buildLabel('Friend\'s Full Name *'),
                  TextFormField(
                    key: const Key('refer_friend_name_field'),
                    controller: _friendNameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: _inputDecoration(
                      hint: 'Enter friend\'s full name',
                      icon: Icons.person_outline_rounded,
                    ),
                    validator: _validateName,
                  ),
                  const SizedBox(height: 12),

                  // Friend's Mobile Number
                  _buildLabel('Friend\'s Mobile Number *'),
                  TextFormField(
                    key: const Key('refer_friend_mobile_field'),
                    controller: _friendMobileController,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s-]')),
                      LengthLimitingTextInputFormatter(15),
                    ],
                    decoration: _inputDecoration(
                      hint: '10-digit mobile number',
                      icon: Icons.phone_outlined,
                      prefixText: '+91 ',
                    ),
                    validator: _validateMobile,
                  ),
                  const SizedBox(height: 12),

                  // Friend's Email (Optional)
                  _buildLabel('Friend\'s Email (Optional)'),
                  TextFormField(
                    key: const Key('refer_friend_email_field'),
                    controller: _friendEmailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: _inputDecoration(
                      hint: 'friend@example.com',
                      icon: Icons.email_outlined,
                    ),
                    validator: _validateEmail,
                  ),
                  const SizedBox(height: 12),

                  // Preferred Doctor (Auto-populated, Read-only)
                  _buildLabel('Preferred Doctor'),
                  TextFormField(
                    key: const Key('refer_preferred_doctor_field'),
                    initialValue: _formattedDoctorName,
                    readOnly: true,
                    decoration: _inputDecoration(
                      hint: '',
                      icon: Icons.medical_services_outlined,
                      readOnly: true,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Doctor Specialization (Auto-populated, Read-only)
                  _buildLabel('Doctor Specialization'),
                  TextFormField(
                    key: const Key('refer_doctor_specialization_field'),
                    initialValue: _doctorSpecialization,
                    readOnly: true,
                    decoration: _inputDecoration(
                      hint: '',
                      icon: Icons.local_hospital_outlined,
                      readOnly: true,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Referral Message (Optional)
                  _buildLabel('Referral Message (Optional)'),
                  TextFormField(
                    key: const Key('refer_friend_message_field'),
                    controller: _messageController,
                    maxLines: 3,
                    minLines: 2,
                    decoration: _inputDecoration(
                      hint: 'Add a short note for the doctor (optional)...',
                      icon: Icons.notes_rounded,
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Medical Attachments Section (Optional, max 5)
                  _buildAttachmentsSection(),
                  const SizedBox(height: 18),

                  // Action Buttons
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('refer_dialog_cancel_btn'),
                          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textDark,
                            side: const BorderSide(color: Color(0xFFCBD5E1)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          child: Text(PatientLocaleService().t('cancel'), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          key: const Key('refer_dialog_submit_btn'),
                          onPressed: (_isSubmitting || _isDoctorUnavailable) ? null : _submitReferral,
                          icon: _isSubmitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.send_rounded, size: 16),
                          label: Text(
                            _isSubmitting
                                ? 'Submitting...'
                                : (_hasPendingUploadRetry ? 'Retry Upload' : 'Submit Referral'),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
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
        ),
      ],
    );
  }

  Widget _buildSuccessView() {
    final friendName = _createdReferral?.referredPatientName ?? _friendNameController.text.trim();
    final refStatus = _createdReferral?.status ?? 'Pending';
    final refId = _createdReferralId ?? '';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        key: const Key('refer_dialog_success_view'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: const BoxDecoration(
              color: Color(0x14047857),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.check_circle_rounded, color: Color(0xFF047857), size: 36),
          ),
          const SizedBox(height: 14),
          Text(PatientLocaleService().t('referral_sent_title'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppTheme.textDark),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            '$friendName has been referred to $_formattedDoctorName ($_doctorSpecialization).',
            style: const TextStyle(fontSize: 13, color: AppTheme.textMedium, height: 1.4),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _summaryRow('Referral ID', refId, valueKey: const Key('refer_success_id_value')),
                const SizedBox(height: 6),
                _summaryRow('Friend', friendName),
                const SizedBox(height: 6),
                _summaryRow('Doctor', _formattedDoctorName),
                const SizedBox(height: 6),
                _summaryRow('Specialization', _doctorSpecialization),
                const SizedBox(height: 6),
                _summaryRow('Status', refStatus),
                if (_uploadedAttachmentFingerprints.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  _summaryRow(
                    'Attachments',
                    '${_uploadedAttachmentFingerprints.length} file(s) attached',
                    valueKey: const Key('refer_success_attachments_value'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('refer_success_track_btn'),
                  onPressed: () {
                    final navContext = Navigator.of(context).context;
                    Navigator.of(context).pop();
                    ReferredPatientsSheet.show(navContext);
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: AppTheme.gsNavy, width: 1.4),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(PatientLocaleService().t('my_referrals'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  key: const Key('refer_success_done_btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(PatientLocaleService().t('done'), style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value, {Key? valueKey}) {
    return Row(
      children: [
        Text(
          '$label:',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            key: valueKey,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
      ),
    );
  }

  Widget _buildAttachmentsSection() {
    return Column(
      key: const Key('refer_dialog_attachments_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (${_attachments.length}/$_maxAttachments)',
          key: const Key('refer_dialog_attachments_heading'),
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
            color: Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildAttachmentPillButton(
                key: const Key('refer_dialog_gallery_btn'),
                label: 'Gallery',
                icon: Icons.photo_outlined,
                onTap: _pickFromGallery,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildAttachmentPillButton(
                key: const Key('refer_dialog_camera_btn'),
                label: 'Camera',
                icon: Icons.camera_alt_outlined,
                onTap: _pickFromCamera,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildAttachmentPillButton(
                key: const Key('refer_dialog_pdf_btn'),
                label: 'PDF',
                icon: Icons.picture_as_pdf_outlined,
                onTap: _pickPdf,
              ),
            ),
          ],
        ),
        if (_attachmentError != null) ...[
          const SizedBox(height: 8),
          Text(
            _attachmentError!,
            key: const Key('refer_dialog_attachment_error'),
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.gsRed,
            ),
          ),
        ],
        if (_attachments.isNotEmpty) ...[
          const SizedBox(height: 10),
          Column(
            children: _attachments.asMap().entries.map((entry) {
              return _buildAttachmentPreviewTile(entry.value, entry.key);
            }).toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildAttachmentPillButton({
    required Key key,
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final disabled = _isSubmitting;
    return Material(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: key,
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: const Color(0xFF334155)),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E293B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAttachmentPreviewTile(PickedRecordFile file, int index) {
    final isPdf = file.isPdf;
    final uploaded = _uploadedAttachmentFingerprints.contains(_attachmentFingerprint(file));
    return Container(
      key: Key('refer_dialog_attachment_item_$index'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: uploaded ? const Color(0xFFA7F3D0) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: isPdf
                ? Container(
                    width: 36,
                    height: 36,
                    color: const Color(0xFFFEF2F2),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.picture_as_pdf_rounded,
                      size: 20,
                      color: AppTheme.gsRed,
                    ),
                  )
                : Image.memory(
                    file.bytes,
                    width: 36,
                    height: 36,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 36,
                      height: 36,
                      color: const Color(0xFFE2E8F0),
                      alignment: Alignment.center,
                      child: const Icon(Icons.image_outlined, size: 18, color: AppTheme.gsNavy),
                    ),
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textDark,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${file.extension.toUpperCase()} • ${_formatFileSize(file.sizeBytes)}${uploaded ? ' • Uploaded' : ''}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: uploaded ? const Color(0xFF047857) : const Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            key: Key('refer_dialog_remove_attachment_$index'),
            tooltip: 'Remove attachment',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: _isSubmitting ? null : () => _removeAttachment(index),
            icon: const Icon(Icons.close_rounded, size: 17, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hint,
    required IconData icon,
    String? prefixText,
    bool readOnly = false,
  }) {
    return InputDecoration(
      hintText: hint,
      prefixText: prefixText,
      prefixIcon: Icon(icon, size: 18, color: readOnly ? const Color(0xFF64748B) : AppTheme.gsNavy),
      filled: true,
      fillColor: readOnly ? const Color(0xFFF1F5F9) : Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.5),
      ),
    );
  }
}
