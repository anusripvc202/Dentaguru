import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/record_file_helper.dart';
import '../../../../core/widgets/responsive_modal_sheet.dart';

/// Responsive Clinic/Hospital "Refer Patient" modal bottom sheet.
///
/// Enforces:
/// - Referring clinic details auto-populated from logged-in clinic (zero manual entry).
/// - Strict clinic-scoped patient selection (search by name, patient ID, or phone; excludes deleted patients).
/// - Two clearly separated destination tabs:
///   Option A: Another Clinic / Hospital (search-only — no full list shown by default)
///   Option B: Individual Doctor (search-only — no full list shown by default)
/// - Mandatory Referral Reason + optional Notes + auto-populated Referral Date.
class ClinicReferPatientSheet extends StatefulWidget {
  final String clinicId;
  final String clinicName;
  final String clinicPhone;
  final String clinicAddress;
  final VoidCallback? onReferralSubmitted;

  const ClinicReferPatientSheet({
    super.key,
    required this.clinicId,
    required this.clinicName,
    this.clinicPhone = '',
    this.clinicAddress = '',
    this.onReferralSubmitted,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String clinicId,
    required String clinicName,
    String clinicPhone = '',
    String clinicAddress = '',
    VoidCallback? onReferralSubmitted,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => ClinicReferPatientSheet(
        clinicId: clinicId,
        clinicName: clinicName,
        clinicPhone: clinicPhone,
        clinicAddress: clinicAddress,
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
  State<ClinicReferPatientSheet> createState() => _ClinicReferPatientSheetState();
}

class _ClinicReferPatientSheetState extends State<ClinicReferPatientSheet> {
  final TextEditingController _patientSearchCtrl = TextEditingController();
  final TextEditingController _destSearchCtrl = TextEditingController();
  final TextEditingController _reasonCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();

  // Patient Mode: 'existing' (associated clinic patients) | 'new' (new / unregistered patient)
  String _patientMode = 'existing';
  final TextEditingController _newPatientNameCtrl = TextEditingController();
  final TextEditingController _newPatientMobileCtrl = TextEditingController();
  final TextEditingController _newPatientAgeCtrl = TextEditingController();
  final TextEditingController _newPatientCityCtrl = TextEditingController();
  final TextEditingController _newPatientPincodeCtrl = TextEditingController();
  String _newPatientGender = '';
  String? _newPatientNameError;
  String? _newPatientMobileError;
  String? _newPatientPincodeError;

  bool _isLoadingPatients = true;
  String? _patientError;
  List<Map<String, dynamic>> _clinicPatients = [];
  Map<String, dynamic>? _selectedPatient;

  // 'clinic' (Option A) | 'doctor' (Option B)
  String _destinationMode = 'clinic';
  bool _isSearchingDestinations = false;
  String? _destSearchError;
  List<Map<String, dynamic>> _clinicDestResults = [];
  List<Map<String, dynamic>> _doctorDestResults = [];
  Map<String, dynamic>? _selectedDestination;

  bool _isSubmitting = false;
  String? _submitError;
  String? _reasonError;
  Timer? _destDebounce;
  Timer? _patientDebounce;

  // Medical Attachments (Optional, max 5 total across Gallery, Camera & PDF)
  static const int _maxAttachments = 5;
  static const Set<String> _allowedImageExtensions = {'jpg', 'jpeg', 'png'};
  final ImagePicker _imagePicker = ImagePicker();
  final List<PickedRecordFile> _attachments = [];
  String? _attachmentError;

  // Safe retry state: prevents duplicate referrals if an attachment upload fails
  String? _pendingReferralDbId;
  final Set<String> _uploadedAttachmentFingerprints = {};
  bool _hasPendingUploadRetry = false;

  @override
  void initState() {
    super.initState();
    _loadClinicPatients();
  }

  @override
  void dispose() {
    _destDebounce?.cancel();
    _patientDebounce?.cancel();
    _patientSearchCtrl.dispose();
    _destSearchCtrl.dispose();
    _reasonCtrl.dispose();
    _notesCtrl.dispose();
    _newPatientNameCtrl.dispose();
    _newPatientMobileCtrl.dispose();
    _newPatientAgeCtrl.dispose();
    _newPatientCityCtrl.dispose();
    _newPatientPincodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadClinicPatients({String search = ''}) async {
    if (!mounted) return;
    setState(() {
      _isLoadingPatients = true;
      _patientError = null;
    });

    final res = await ApiService().fetchClinicPatients(search: search);
    if (!mounted) return;
    setState(() {
      _isLoadingPatients = false;
      if (res.succeeded) {
        _clinicPatients = res.patients;
      } else {
        _clinicPatients = [];
        _patientError = res.error ?? 'Failed to load clinic patients.';
      }
    });
  }

  void _onPatientSearchChanged(String val) {
    _patientDebounce?.cancel();
    _patientDebounce = Timer(const Duration(milliseconds: 220), () {
      _loadClinicPatients(search: val.trim());
    });
  }

  Future<void> _runDestinationSearch(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      if (!mounted) return;
      setState(() {
        _isSearchingDestinations = false;
        _destSearchError = null;
        _clinicDestResults = [];
        _doctorDestResults = [];
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _isSearchingDestinations = true;
      _destSearchError = null;
    });

    final res = await ApiService().searchClinicReferralDestinations(
      type: _destinationMode,
      query: query,
    );
    if (!mounted) return;
    setState(() {
      _isSearchingDestinations = false;
      _destSearchError = res.error;
      _clinicDestResults = res.clinics;
      _doctorDestResults = res.doctors;
    });
  }

  void _onDestSearchChanged(String val) {
    _destDebounce?.cancel();
    final trimmed = val.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _isSearchingDestinations = false;
        _destSearchError = null;
        _clinicDestResults = [];
        _doctorDestResults = [];
      });
      return;
    }
    _destDebounce = Timer(const Duration(milliseconds: 220), () {
      _runDestinationSearch(trimmed);
    });
  }

  void _switchDestinationMode(String mode) {
    if (_destinationMode == mode) return;
    setState(() {
      _destinationMode = mode;
      _selectedDestination = null;
      _destSearchCtrl.clear();
      _clinicDestResults = [];
      _doctorDestResults = [];
      _destSearchError = null;
      _submitError = null;
    });
  }

  String _formatTodayLabel() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${now.day.toString().padLeft(2, '0')} ${months[now.month - 1]} ${now.year}';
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
      final override = ClinicReferPatientSheet.debugPickGalleryOverride;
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
        } catch (_) {}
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
      final override = ClinicReferPatientSheet.debugPickCameraOverride;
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
    } catch (_) {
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
      final override = ClinicReferPatientSheet.debugPickPdfOverride;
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

  String _normalizeIndianMobile10(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 12 && digits.startsWith('91')) {
      return digits.substring(2);
    }
    if (digits.length == 11 && digits.startsWith('0')) {
      return digits.substring(1);
    }
    if (digits.length == 10) {
      return digits;
    }
    return '';
  }

  Future<void> _submitReferral() async {
    final reason = _reasonCtrl.text.trim();
    final notes = _notesCtrl.text.trim();
    final isNewPatient = _patientMode == 'new';

    String newName = '';
    String newMobile10 = '';
    String newAge = '';
    String newCity = '';
    String newPincode = '';
    String? nameErr;
    String? mobileErr;
    String? pinErr;

    if (isNewPatient) {
      newName = _newPatientNameCtrl.text.trim();
      newMobile10 = _normalizeIndianMobile10(_newPatientMobileCtrl.text);
      newAge = _newPatientAgeCtrl.text.trim();
      newCity = _newPatientCityCtrl.text.trim();
      newPincode = _newPatientPincodeCtrl.text.trim();

      if (newName.isEmpty) {
        nameErr = 'Patient full name is required.';
      } else if (newName.length < 2) {
        nameErr = 'Enter at least 2 characters.';
      }
      if (_newPatientMobileCtrl.text.trim().isEmpty) {
        mobileErr = 'Mobile number is required.';
      } else if (!RegExp(r'^[6-9]\d{9}$').hasMatch(newMobile10)) {
        mobileErr = 'Enter a valid 10-digit Indian mobile number.';
      }
      if (newPincode.isNotEmpty && !RegExp(r'^\d{6}$').hasMatch(newPincode)) {
        pinErr = 'Enter a valid 6-digit pincode.';
      }
    }

    setState(() {
      _reasonError = reason.isEmpty ? 'Referral Reason is required.' : null;
      _newPatientNameError = nameErr;
      _newPatientMobileError = mobileErr;
      _newPatientPincodeError = pinErr;
      _submitError = null;
      _attachmentError = null;
    });

    if (isNewPatient) {
      if (nameErr != null || mobileErr != null || pinErr != null) {
        return;
      }
    } else if (_selectedPatient == null) {
      setState(() => _submitError = 'Please select a patient from your clinic or switch to New Patient.');
      return;
    }
    if (_selectedDestination == null) {
      setState(() => _submitError = 'Please search and select a destination clinic or doctor.');
      return;
    }
    if (reason.isEmpty) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    try {
      final pat = isNewPatient ? const <String, dynamic>{} : _selectedPatient!;
      final dest = _selectedDestination!;
      final isClinicDest = _destinationMode == 'clinic';
      final sessionUserId = (SessionService().currentSession?.userId ?? '').trim();
      final referrerId = sessionUserId.isNotEmpty ? sessionUserId : widget.clinicId;
      final targetDoctorId = isClinicDest ? '' : (dest['id'] ?? '').toString().trim();
      final targetClinicId = isClinicDest
          ? (dest['id'] ?? dest['clinicId'] ?? '').toString().trim()
          : (dest['clinicId'] ?? '').toString().trim();
      final patId = isNewPatient ? '' : (pat['id'] ?? pat['patientId'] ?? '').toString().trim();
      final patName = isNewPatient ? newName : (pat['name'] ?? '').toString().trim();
      final patMobile = isNewPatient ? newMobile10 : (pat['phone'] ?? '').toString().trim();
      final patAge = isNewPatient ? newAge : (pat['age'] ?? '').toString().trim();
      final patGender = isNewPatient ? _newPatientGender : (pat['gender'] ?? '').toString().trim();
      final patCity = isNewPatient ? newCity : (pat['city'] ?? '').toString().trim();
      final patPincode = isNewPatient ? newPincode : (pat['pincode'] ?? '').toString().trim();
      final patLocation = isNewPatient ? newCity : (pat['address'] ?? pat['city'] ?? '').toString().trim();

      // Step 1: Create referral ONCE (reused on attachment upload retry to avoid duplicates)
      if (_pendingReferralDbId == null) {
        final res = await PatientProblemService().submitPatientReferral(
          referredPatientId: patId,
          referredPatientName: patName,
          referredPatientMobile: patMobile,
          referredPatientAge: patAge,
          referredPatientGender: patGender,
          referredPatientCity: patCity,
          referredPatientPincode: patPincode,
          referredPatientLocation: patLocation,
          requiredSpecialist: isClinicDest
              ? 'Clinic Referral'
              : (dest['specialty'] ?? dest['speciality'] ?? 'Specialist Consultation').toString().trim(),
          clinicalComplaint: notes.isNotEmpty ? '$reason | Notes: $notes' : reason,
          referralReason: reason,
          notes: notes,
          doctorId: targetDoctorId,
          clinicId: targetClinicId,
          referrerPatientId: referrerId,
          doctorName: isClinicDest ? null : (dest['name'] ?? '').toString().trim(),
          doctorClinicName: (dest['clinicName'] ?? '').toString().trim(),
          doctorLocation: (dest['clinicAddress'] ?? dest['location'] ?? '').toString().trim(),
          doctorCity: (dest['city'] ?? '').toString().trim(),
          doctorPincode: (dest['pincode'] ?? '').toString().trim(),
          doctorPhone: (dest['phone'] ?? '').toString().trim(),
          autoCreateReferredPatient: false,
        );

        if (!mounted) return;
        if (res['success'] != true) {
          setState(() {
            _isSubmitting = false;
            _submitError = res['message']?.toString() ?? 'Failed to submit referral. Please try again.';
          });
          return;
        }

        final createdDbId = (res['referral'] is Map
                ? (res['referral']['id'] ?? '').toString()
                : (res['referralId'] ?? '').toString())
            .trim();
        _pendingReferralDbId =
            createdDbId.isNotEmpty ? createdDbId : 'REF-${DateTime.now().millisecondsSinceEpoch}';
      }

      // Step 2: Upload any pending medical attachments associated with `_pendingReferralDbId`
      if (_attachments.isNotEmpty) {
        final uploadOwnerPatientId = patId.isNotEmpty ? patId : referrerId;
        final failedNames = <String>[];
        for (final att in _attachments) {
          final fp = _attachmentFingerprint(att);
          if (_uploadedAttachmentFingerprints.contains(fp)) continue;
          try {
            final uploadRes = await ApiService().uploadPatientDentalRecord(
              patientId: uploadOwnerPatientId,
              patientName: patName,
              title: 'Referral Document: ${att.name}',
              category: att.isPdf ? 'Medical Report' : 'X-Ray / Scan',
              description:
                  'Clinic referral attachment from ${widget.clinicName}. Reason: $reason${notes.isNotEmpty ? ' | Notes: $notes' : ''}',
              doctorId: targetDoctorId,
              doctorName: isClinicDest ? '' : (dest['name'] ?? '').toString().trim(),
              referralId: _pendingReferralDbId!,
              destinationClinicId: targetClinicId,
              hospitalOrLabName: (dest['clinicName'] ?? widget.clinicName).toString().trim(),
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
            _submitError =
                'Referral created, but ${failedNames.length} attachment(s) failed to upload (${failedNames.join(', ')}). Tap "Retry Upload" to upload without creating a duplicate referral.';
          });
          return;
        }
      }

      if (!mounted) return;
      widget.onReferralSubmitted?.call();
      Navigator.of(context).pop(true);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            isClinicDest
                ? 'Patient referred to ${dest['clinicName'] ?? 'destination clinic'} successfully.'
                : 'Patient referred to ${dest['name'] ?? 'specialist doctor'} successfully.',
          ),
          backgroundColor: AppTheme.gsNavy,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = 'Unable to submit referral: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final destQuery = _destSearchCtrl.text.trim();
    final activeResults = _destinationMode == 'clinic' ? _clinicDestResults : _doctorDestResults;
    final String clinicTitle = widget.clinicName.trim().isNotEmpty ? widget.clinicName.trim() : 'Your Clinic';

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: responsiveSheetMaxHeight(context, factor: 0.92),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 12,
            bottom: responsiveSheetBottomPadding(context, extra: 18),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.gsNavy.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.person_add_alt_1_rounded, color: AppTheme.gsNavy, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Refer Patient',
                          key: Key('clinic_refer_sheet_title'),
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Referring Clinic: $clinicTitle',
                          key: const Key('clinic_refer_auto_clinic_label'),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                  ),
                ],
              ),
              const Divider(height: 20, color: Color(0xFFE2E8F0)),

              Flexible(
                child: SingleChildScrollView(
                  key: const Key('clinic_refer_patient_scroll_view'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── STEP 1: SELECT EXISTING OR ENTER NEW PATIENT ──
                      const Text(
                        '1. Select Patient',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _buildModeChip(
                              key: const Key('clinic_refer_patient_mode_existing'),
                              icon: Icons.people_outline_rounded,
                              label: 'Existing Patient',
                              selected: _patientMode == 'existing',
                              onTap: () => setState(() {
                                _patientMode = 'existing';
                                _submitError = null;
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildModeChip(
                              key: const Key('clinic_refer_patient_mode_new'),
                              icon: Icons.person_add_alt_1_outlined,
                              label: 'New Patient',
                              selected: _patientMode == 'new',
                              onTap: () => setState(() {
                                _patientMode = 'new';
                                _submitError = null;
                              }),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_patientMode == 'new')
                        _buildNewPatientForm()
                      else ...[
                        TextField(
                          key: const Key('clinic_refer_patient_search_input'),
                          controller: _patientSearchCtrl,
                          onChanged: _onPatientSearchChanged,
                          decoration: InputDecoration(
                            hintText: 'Search patient by name, patient ID, or phone',
                            prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                            suffixIcon: _patientSearchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded, size: 18),
                                    onPressed: () {
                                      _patientSearchCtrl.clear();
                                      _loadClinicPatients();
                                    },
                                  )
                                : null,
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (_isLoadingPatients)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                        )
                      else if (_patientError != null)
                        _buildInfoBanner(_patientError!, isError: true)
                      else if (_clinicPatients.isEmpty)
                        _buildInfoBanner('No matching patients found for your clinic.')
                      else
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 190),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: _clinicPatients.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final p = _clinicPatients[idx];
                              final pid = (p['id'] ?? p['patientId'] ?? '').toString().trim();
                              final pname = (p['name'] ?? 'Patient').toString().trim();
                              final pphone = (p['phone'] ?? '').toString().trim();
                              final page = (p['age'] ?? '').toString().trim();
                              final isSelected = _selectedPatient != null &&
                                  (_selectedPatient!['id'] ?? '').toString().trim() == pid;
                              final shortPid = pid.length > 10 ? pid.substring(0, 10) : pid;

                              return InkWell(
                                key: Key('clinic_refer_patient_item_$pid'),
                                onTap: () => setState(() {
                                  _selectedPatient = p;
                                  _submitError = null;
                                }),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  padding: const EdgeInsets.all(11),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? AppTheme.gsNavy.withValues(alpha: 0.08)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                                      width: isSelected ? 1.5 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 17,
                                        backgroundColor: isSelected
                                            ? AppTheme.gsNavy
                                            : const Color(0xFFE2E8F0),
                                        child: Text(
                                          pname.isNotEmpty ? pname[0].toUpperCase() : 'P',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: isSelected ? Colors.white : AppTheme.gsNavy,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              pname,
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF0F172A),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              [
                                                if (shortPid.isNotEmpty) 'ID: $shortPid',
                                                if (pphone.isNotEmpty) pphone,
                                                if (page.isNotEmpty && page.toLowerCase() != 'not specified') 'Age: $page',
                                              ].join(' • '),
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                color: Color(0xFF64748B),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (isSelected)
                                        const Icon(Icons.check_circle_rounded, color: AppTheme.gsNavy, size: 20),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),

                      // ── STEP 2: REFER TO (CLINIC OR DOCTOR) ──
                      const Text(
                        '2. Refer To — Choose Destination',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _buildModeChip(
                              key: const Key('clinic_refer_dest_tab_clinic'),
                              icon: Icons.local_hospital_outlined,
                              label: 'Another Clinic',
                              selected: _destinationMode == 'clinic',
                              onTap: () => _switchDestinationMode('clinic'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildModeChip(
                              key: const Key('clinic_refer_dest_tab_doctor'),
                              icon: Icons.medical_services_outlined,
                              label: 'Individual Doctor',
                              selected: _destinationMode == 'doctor',
                              onTap: () => _switchDestinationMode('doctor'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('clinic_refer_dest_search_input'),
                        controller: _destSearchCtrl,
                        onChanged: _onDestSearchChanged,
                        decoration: InputDecoration(
                          hintText: _destinationMode == 'clinic'
                              ? 'Search clinic by name, city, pincode, or address'
                              : 'Search doctor by name, speciality, clinic, pincode, or address',
                          prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                          suffixIcon: destQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: () {
                                    _destSearchCtrl.clear();
                                    _onDestSearchChanged('');
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (destQuery.isEmpty && _selectedDestination == null)
                        _buildInfoBanner(
                          _destinationMode == 'clinic'
                              ? 'Enter a clinic name, city, pincode, or address to find a destination clinic.'
                              : 'Enter a doctor name, speciality, clinic name, or address to find a specialist doctor.',
                        )
                      else if (_isSearchingDestinations)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                        )
                      else if (_destSearchError != null)
                        _buildInfoBanner(_destSearchError!, isError: true)
                      else if (destQuery.isNotEmpty && activeResults.isEmpty)
                        _buildInfoBanner(
                          _destinationMode == 'clinic'
                              ? 'No matching active clinics found.'
                              : 'No matching available doctors found.',
                        )
                      else if (activeResults.isNotEmpty)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 190),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: activeResults.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final item = activeResults[idx];
                              final itemId = (item['id'] ?? '').toString().trim();
                              final isSelected = _selectedDestination != null &&
                                  (_selectedDestination!['id'] ?? '').toString().trim() == itemId;

                              final isClinic = _destinationMode == 'clinic';
                              final title = isClinic
                                  ? (item['clinicName'] ?? 'Clinic').toString().trim()
                                  : (item['name'] ?? 'Doctor').toString().trim();
                              final subtitle = isClinic
                                  ? [
                                      (item['clinicAddress'] ?? item['location'] ?? '').toString().trim(),
                                      (item['city'] ?? '').toString().trim(),
                                      (item['pincode'] ?? '').toString().trim(),
                                    ].where((s) => s.isNotEmpty).join(', ')
                                  : [
                                      (item['specialty'] ?? '').toString().trim(),
                                      (item['qualification'] ?? '').toString().trim(),
                                      (item['clinicName'] ?? '').toString().trim(),
                                      (item['city'] ?? '').toString().trim(),
                                    ].where((s) => s.isNotEmpty).join(' • ');
                              final contact = isClinic ? (item['phone'] ?? '').toString().trim() : '';

                              return InkWell(
                                key: Key('clinic_refer_dest_item_${_destinationMode}_$itemId'),
                                onTap: () => setState(() {
                                  _selectedDestination = item;
                                  _submitError = null;
                                }),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  padding: const EdgeInsets.all(11),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? AppTheme.gsNavy.withValues(alpha: 0.08)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                                      width: isSelected ? 1.5 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 36,
                                        height: 36,
                                        decoration: BoxDecoration(
                                          color: isClinic
                                              ? const Color(0x14012A58)
                                              : const Color(0x14FE3434),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Icon(
                                          isClinic
                                              ? Icons.local_hospital_rounded
                                              : Icons.medical_services_rounded,
                                          size: 18,
                                          color: isClinic ? AppTheme.gsNavy : AppTheme.gsRed,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    title,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: Color(0xFF0F172A),
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: isClinic
                                                        ? const Color(0x14012A58)
                                                        : const Color(0x14FE3434),
                                                    borderRadius: BorderRadius.circular(999),
                                                  ),
                                                  child: Text(
                                                    isClinic ? 'Clinic' : 'Doctor',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w700,
                                                      color: isClinic ? AppTheme.gsNavy : AppTheme.gsRed,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (subtitle.isNotEmpty)
                                              Text(
                                                subtitle,
                                                style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            if (contact.isNotEmpty)
                                              Text(
                                                'Contact: $contact',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppTheme.gsNavy,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (isSelected)
                                        const Icon(Icons.check_circle_rounded, color: AppTheme.gsNavy, size: 20),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 18),

                      // ── STEP 3: REFERRAL FORM SUMMARY & REASON ──
                      const Text(
                        '3. Referral Details',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        key: const Key('clinic_refer_summary_card'),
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
                            _summaryRow('Referring Clinic', clinicTitle),
                            _summaryRow(
                              'Patient',
                              _patientMode == 'new'
                                  ? (_newPatientNameCtrl.text.trim().isNotEmpty
                                      ? '${_newPatientNameCtrl.text.trim()}${_newPatientMobileCtrl.text.trim().isNotEmpty ? ' (${_newPatientMobileCtrl.text.trim()})' : ''}'
                                      : 'Enter new patient details')
                                  : (_selectedPatient != null
                                      ? '${_selectedPatient!['name']} (${_selectedPatient!['phone'] ?? ''})'
                                      : 'Not selected yet'),
                            ),
                            _summaryRow(
                              _destinationMode == 'clinic' ? 'Destination Clinic' : 'Destination Doctor',
                              _selectedDestination != null
                                  ? (_destinationMode == 'clinic'
                                      ? (_selectedDestination!['clinicName'] ?? '').toString()
                                      : '${_selectedDestination!['name']} (${_selectedDestination!['specialty'] ?? ''})')
                                  : 'Not selected yet',
                            ),
                            _summaryRow('Referral Date', _formatTodayLabel()),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      RichText(
                        text: const TextSpan(
                          text: 'Referral Reason ',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                          children: [
                            TextSpan(text: '*', style: TextStyle(color: AppTheme.gsRed)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('clinic_refer_reason_input'),
                        controller: _reasonCtrl,
                        maxLines: 2,
                        onChanged: (_) {
                          if (_reasonError != null) {
                            setState(() => _reasonError = null);
                          }
                        },
                        decoration: InputDecoration(
                          hintText: 'Enter clinical reason for referring this patient',
                          errorText: _reasonError,
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Notes / Additional Information (Optional)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('clinic_refer_notes_input'),
                        controller: _notesCtrl,
                        maxLines: 2,
                        decoration: InputDecoration(
                          hintText: 'Add relevant clinical notes or special instructions',
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      _buildAttachmentsSection(),
                      if (_submitError != null) ...[
                        const SizedBox(height: 10),
                        _buildInfoBanner(_submitError!, isError: true),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton.icon(
                          key: const Key('clinic_refer_submit_btn'),
                          onPressed: _isSubmitting ? null : _submitReferral,
                          icon: _isSubmitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.send_rounded, size: 18, color: Colors.white),
                          label: Text(
                            _isSubmitting
                                ? 'Submitting Referral...'
                                : (_hasPendingUploadRetry ? 'Retry Upload' : 'Submit Referral'),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            elevation: 0,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeChip({
    required Key key,
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? AppTheme.gsNavy : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: selected ? Colors.white : AppTheme.gsNavy),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              '$label:',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNewPatientForm() {
    InputDecoration dec(String hint, {String? errorText}) => InputDecoration(
          hintText: hint,
          errorText: errorText,
          filled: true,
          fillColor: Colors.white,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
        );

    return Container(
      key: const Key('clinic_refer_new_patient_form'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RichText(
            text: const TextSpan(
              text: 'Patient Full Name ',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
              children: [TextSpan(text: '*', style: TextStyle(color: AppTheme.gsRed))],
            ),
          ),
          const SizedBox(height: 5),
          TextField(
            key: const Key('clinic_refer_new_patient_name'),
            controller: _newPatientNameCtrl,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) {
              setState(() {
                if (_newPatientNameError != null) _newPatientNameError = null;
              });
            },
            decoration: dec('Enter patient full name', errorText: _newPatientNameError),
          ),
          const SizedBox(height: 10),
          RichText(
            text: const TextSpan(
              text: 'Mobile Number ',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
              children: [TextSpan(text: '*', style: TextStyle(color: AppTheme.gsRed))],
            ),
          ),
          const SizedBox(height: 5),
          TextField(
            key: const Key('clinic_refer_new_patient_mobile'),
            controller: _newPatientMobileCtrl,
            keyboardType: TextInputType.phone,
            onChanged: (_) {
              setState(() {
                if (_newPatientMobileError != null) _newPatientMobileError = null;
              });
            },
            decoration: dec('e.g. 9876543210 or +91 9876543210', errorText: _newPatientMobileError),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Age (Optional)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      key: const Key('clinic_refer_new_patient_age'),
                      controller: _newPatientAgeCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(3),
                      ],
                      decoration: dec('e.g. 34'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Gender (Optional)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                    const SizedBox(height: 4),
                    DropdownButtonFormField<String>(
                      key: const Key('clinic_refer_new_patient_gender'),
                      initialValue: _newPatientGender.isEmpty ? null : _newPatientGender,
                      isExpanded: true,
                      decoration: dec('Select'),
                      items: const [
                        DropdownMenuItem(value: 'Male', child: Text('Male')),
                        DropdownMenuItem(value: 'Female', child: Text('Female')),
                        DropdownMenuItem(value: 'Other', child: Text('Other')),
                      ],
                      onChanged: (val) => setState(() => _newPatientGender = val ?? ''),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'City (Optional)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      key: const Key('clinic_refer_new_patient_city'),
                      controller: _newPatientCityCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: dec('e.g. Warangal'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Pincode (Optional)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      key: const Key('clinic_refer_new_patient_pincode'),
                      controller: _newPatientPincodeCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      onChanged: (_) {
                        if (_newPatientPincodeError != null) {
                          setState(() => _newPatientPincodeError = null);
                        }
                      },
                      decoration: dec('e.g. 506001', errorText: _newPatientPincodeError),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAttachmentsSection() {
    return Column(
      key: const Key('clinic_refer_attachments_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (${_attachments.length}/$_maxAttachments)',
          key: const Key('clinic_refer_attachments_heading'),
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
                key: const Key('clinic_refer_gallery_btn'),
                label: 'Gallery',
                icon: Icons.photo_outlined,
                onTap: _pickFromGallery,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildAttachmentPillButton(
                key: const Key('clinic_refer_camera_btn'),
                label: 'Camera',
                icon: Icons.camera_alt_outlined,
                onTap: _pickFromCamera,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildAttachmentPillButton(
                key: const Key('clinic_refer_pdf_btn'),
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
            key: const Key('clinic_refer_attachment_error'),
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
      key: Key('clinic_refer_attachment_item_$index'),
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
            key: Key('clinic_refer_remove_attachment_$index'),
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

  Widget _buildInfoBanner(String text, {bool isError = false}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isError ? const Color(0x14FE3434) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isError ? const Color(0x40FE3434) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: isError ? AppTheme.gsRed : const Color(0xFF64748B),
        ),
      ),
    );
  }
}
