import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/record_file_helper.dart';
import '../../../../core/utils/selection_toggle_helper.dart';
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
  final String initialDestinationMode;
  final Map<String, dynamic>? initialSelectedDoctor;
  final Map<String, dynamic>? initialSelectedClinic;
  final VoidCallback? onReferralSubmitted;

  const ClinicReferPatientSheet({
    super.key,
    required this.clinicId,
    required this.clinicName,
    this.clinicPhone = '',
    this.clinicAddress = '',
    this.initialDestinationMode = 'clinic',
    this.initialSelectedDoctor,
    this.initialSelectedClinic,
    this.onReferralSubmitted,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String clinicId,
    required String clinicName,
    String clinicPhone = '',
    String clinicAddress = '',
    String initialDestinationMode = 'clinic',
    Map<String, dynamic>? initialSelectedDoctor,
    Map<String, dynamic>? initialSelectedClinic,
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
        initialDestinationMode: initialDestinationMode,
        initialSelectedDoctor: initialSelectedDoctor,
        initialSelectedClinic: initialSelectedClinic,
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

  // Clinic-scoped doctor selection state (Option B: defaults to logged-in clinic)
  String _selectedDoctorClinicId = '';
  String _selectedDoctorClinicName = '';
  String _selectedDoctorClinicLocation = '';
  bool _hasPreselectedClinicForDoctors = false;
  bool _isLockedToPreselectedDoctor = false;
  List<Map<String, dynamic>> _clinicScopedDoctors = [];
  bool _isLoadingClinicDoctors = false;
  String? _clinicDoctorsError;
  int _clinicDoctorsSeq = 0;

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
    final preDoc = widget.initialSelectedDoctor;
    final preClinic = widget.initialSelectedClinic;
    if (preDoc != null) {
      _destinationMode = 'doctor';
      _isLockedToPreselectedDoctor = true;
      _selectedDestination = Map<String, dynamic>.from(preDoc);
      final activeClinics = _resolvedClinicsForDoctorMap(_selectedDestination!);
      if (activeClinics.isNotEmpty) {
        final first = activeClinics.first;
        _selectedDoctorClinicId = (first['clinicId'] ?? '').trim();
        _selectedDoctorClinicName = (first['clinicName'] ?? '').trim();
        _selectedDoctorClinicLocation = [
          (first['clinicAddress'] ?? '').trim(),
          (first['city'] ?? '').trim(),
        ].where((s) => s.isNotEmpty).join(', ');
      } else {
        // Never attribute the logged-in clinic when the favourite doctor has no active clinic association
        _selectedDoctorClinicId = '';
        _selectedDoctorClinicName = '';
        _selectedDoctorClinicLocation = '';
      }
    } else if (preClinic != null) {
      final preClinicId = (preClinic['id'] ?? preClinic['clinicId'] ?? '').toString().trim();
      final preClinicName = (preClinic['clinicName'] ?? preClinic['clinic_name'] ?? '').toString().trim();
      final preClinicLoc = [
        (preClinic['clinicAddress'] ?? preClinic['location'] ?? '').toString().trim(),
        (preClinic['city'] ?? '').toString().trim(),
      ].where((s) => s.isNotEmpty).join(', ');
      if (widget.initialDestinationMode == 'doctor' && preClinicId.isNotEmpty) {
        _destinationMode = 'doctor';
        _hasPreselectedClinicForDoctors = true;
        _selectedDestination = null;
        _selectedDoctorClinicId = preClinicId;
        _selectedDoctorClinicName = preClinicName;
        _selectedDoctorClinicLocation = preClinicLoc;
      } else {
        _destinationMode = 'clinic';
        _selectedDestination = Map<String, dynamic>.from(preClinic);
        _selectedDoctorClinicId = widget.clinicId.trim();
        _selectedDoctorClinicName = widget.clinicName.trim();
        _selectedDoctorClinicLocation = widget.clinicAddress.trim();
      }
    } else {
      _destinationMode = widget.initialDestinationMode == 'doctor' ? 'doctor' : 'clinic';
      _selectedDoctorClinicId = widget.clinicId.trim();
      _selectedDoctorClinicName = widget.clinicName.trim();
      _selectedDoctorClinicLocation = widget.clinicAddress.trim();
    }
    _loadClinicPatients();
    if (_destinationMode == 'doctor' && !_isLockedToPreselectedDoctor) {
      _loadDoctorsForSelectedClinic(
        _selectedDoctorClinicId,
        clinicName: _selectedDoctorClinicName,
        preservePreselected: preDoc != null,
      );
    }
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

  List<ClinicModel> _eligibleDoctorFilterClinics() {
    final seen = <String>{};
    final out = <ClinicModel>[];
    final ownId = widget.clinicId.trim();
    if (ownId.isNotEmpty) {
      seen.add(ownId);
      out.add(ClinicModel(
        id: ownId,
        clinicName: widget.clinicName.trim().isNotEmpty ? widget.clinicName.trim() : 'Your Clinic',
        location: widget.clinicAddress.trim(),
        phone: widget.clinicPhone.trim(),
        verified: true,
        verificationStatus: 'APPROVED',
      ));
    }
    for (final c in PatientProblemService().allClinics) {
      final cid = c.id.trim();
      if (cid.isEmpty || !seen.add(cid)) continue;
      final v = c.verificationStatus.trim().toUpperCase();
      final isPendingOrBad = v == 'PENDING' ||
          v == 'PENDING_VERIFICATION' ||
          v == 'REJECTED' ||
          v == 'SUSPENDED' ||
          v == 'DELETED';
      if (isPendingOrBad) continue;
      if (!c.verified && v != 'VERIFIED' && v != 'APPROVED') continue;
      out.add(c);
    }
    final selectedCid = _selectedDoctorClinicId.trim();
    if (selectedCid.isNotEmpty && seen.add(selectedCid)) {
      out.add(ClinicModel(
        id: selectedCid,
        clinicName: _selectedDoctorClinicName.trim().isNotEmpty
            ? _selectedDoctorClinicName.trim()
            : 'Selected Clinic',
        location: '',
        verified: true,
        verificationStatus: 'APPROVED',
      ));
    }
    return out;
  }

  Map<String, dynamic> _normalizeClinicDoctorMap(Map<dynamic, dynamic> raw, String fallbackClinicId, String fallbackClinicName) {
    final userObj = raw['users'] is Map ? Map<String, dynamic>.from(raw['users'] as Map) : const <String, dynamic>{};
    final clinicObj = raw['clinics'] is Map ? Map<String, dynamic>.from(raw['clinics'] as Map) : const <String, dynamic>{};
    final id = (raw['id'] ?? raw['_id'] ?? '').toString().trim();
    final userId = (raw['userId'] ?? raw['user_id'] ?? userObj['id'] ?? '').toString().trim();
    final name = (raw['name'] ?? userObj['name'] ?? '').toString().trim();
    final specialty = (raw['specialty'] ?? raw['speciality'] ?? '').toString().trim();
    final qualification = (raw['qualification'] ?? raw['qualifications'] ?? '').toString().trim();
    final rawClinicId = (raw['clinicId'] ?? raw['clinic_id'] ?? clinicObj['id'] ?? '').toString().trim();
    final rawClinicName = (raw['clinicName'] ?? raw['clinic_name'] ?? clinicObj['clinic_name'] ?? clinicObj['clinicName'] ?? '').toString().trim();
    final city = (raw['city'] ?? userObj['city'] ?? '').toString().trim();
    final pincode = (raw['pincode'] ?? userObj['pincode'] ?? '').toString().trim();
    final address = (raw['clinicAddress'] ?? raw['clinic_address'] ?? clinicObj['location'] ?? raw['location'] ?? '').toString().trim();
    final verification = (raw['verificationStatus'] ?? raw['verification_status'] ?? '').toString().trim().toUpperCase();
    final accountStatus = (raw['accountStatus'] ?? raw['account_status'] ?? userObj['account_status'] ?? '').toString().trim().toUpperCase();
    final isDeleted = raw['isDeleted'] == true ||
        raw['is_deleted'] == true ||
        userObj['is_deleted'] == true ||
        accountStatus == 'DELETED' ||
        verification == 'DELETED';
    final isInactive = accountStatus == 'SUSPENDED' || accountStatus == 'INACTIVE' || accountStatus == 'DISABLED';
    final isApproved = raw['isApproved'] == true ||
        verification == 'APPROVED' ||
        verification == 'VERIFIED' ||
        (raw['isApproved'] != false &&
            verification != 'PENDING' &&
            verification != 'PENDING_VERIFICATION' &&
            verification != 'REJECTED' &&
            verification != 'SUSPENDED');
    final isAvailable = raw['isAvailable'] != false &&
        (raw['availabilityStatus'] ?? raw['availability_status'] ?? 'Available').toString().trim().toLowerCase() != 'unavailable';
    final rawAssoc = raw['associatedClinics'] is List ? raw['associatedClinics'] as List : const [];
    final assoc = DoctorModel.parseAssociatedClinics(rawAssoc);

    return <String, dynamic>{
      'id': id,
      'userId': userId,
      'name': name,
      'specialty': specialty,
      'qualification': qualification,
      'clinicId': rawClinicId,
      'clinicName': rawClinicName,
      'city': city,
      'pincode': pincode,
      'clinicAddress': address,
      'isDeleted': isDeleted,
      'isInactive': isInactive,
      'isApproved': isApproved,
      'isAvailable': isAvailable,
      'associatedClinics': assoc,
    };
  }

  Future<void> _loadDoctorsForSelectedClinic(
    String targetClinicId, {
    String clinicName = '',
    bool preservePreselected = false,
  }) async {
    final cleanId = targetClinicId.trim();
    final seq = ++_clinicDoctorsSeq;
    if (cleanId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _clinicScopedDoctors = [];
        _doctorDestResults = [];
        _isLoadingClinicDoctors = false;
        _clinicDoctorsError = null;
        if (!preservePreselected) _selectedDestination = null;
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _selectedDoctorClinicId = cleanId;
      _selectedDoctorClinicName = clinicName.trim();
      _isLoadingClinicDoctors = true;
      _clinicDoctorsError = null;
      if (!preservePreselected) _selectedDestination = null;
    });

    try {
      final rawList = await ApiService().fetchClinicDentists(
        cleanId,
        includeUnavailable: false,
      );
      if (!mounted || seq != _clinicDoctorsSeq) return;

      final apiOk = ApiService().lastFetchClinicDentistsSucceeded;
      if (!apiOk) {
        setState(() {
          _clinicScopedDoctors = [];
          _doctorDestResults = [];
          _isLoadingClinicDoctors = false;
          _clinicDoctorsError = 'Unable to load doctors for this clinic.';
          if (!preservePreselected) _selectedDestination = null;
        });
        return;
      }

      final seenIds = <String>{};
      final eligible = <Map<String, dynamic>>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final normalized = _normalizeClinicDoctorMap(item, cleanId, clinicName);
        final docId = (normalized['id'] ?? '').toString().trim();
        final docUserId = (normalized['userId'] ?? '').toString().trim();
        final dedupKey = docId.isNotEmpty ? docId : docUserId;
        if (dedupKey.isEmpty || !seenIds.add(dedupKey)) continue;
        if (normalized['isDeleted'] == true ||
            normalized['isInactive'] == true ||
            normalized['isApproved'] != true ||
            normalized['isAvailable'] != true) {
          continue;
        }
        eligible.add(normalized);
      }

      Map<String, dynamic>? nextSelected = _selectedDestination;
      if (preservePreselected && nextSelected != null) {
        final preId = (nextSelected['id'] ?? '').toString().trim();
        final matching = eligible.where((d) => (d['id'] ?? '').toString().trim() == preId).firstOrNull;
        nextSelected = matching ?? nextSelected;
      } else if (nextSelected != null) {
        final selId = (nextSelected['id'] ?? '').toString().trim();
        final stillInClinic = eligible.any((d) => (d['id'] ?? '').toString().trim() == selId);
        if (!stillInClinic) nextSelected = null;
      }

      setState(() {
        _clinicScopedDoctors = eligible;
        _isLoadingClinicDoctors = false;
        _clinicDoctorsError = null;
        _selectedDestination = nextSelected;
        _doctorDestResults = _filterClinicScopedDoctors(_destSearchCtrl.text);
      });
    } catch (_) {
      if (!mounted || seq != _clinicDoctorsSeq) return;
      setState(() {
        _clinicScopedDoctors = [];
        _doctorDestResults = [];
        _isLoadingClinicDoctors = false;
        _clinicDoctorsError = 'Unable to load doctors for this clinic.';
      });
    }
  }

  List<Map<String, String>> _resolvedClinicsForDoctorMap(Map<String, dynamic> doc) {
    final seen = <String>{};
    final out = <Map<String, String>>[];
    const genericPlaceholders = {
      '',
      'independent practice',
      'gs health partner clinic',
      'gs health medical center',
      'gs health practice',
      'gs health care clinic',
    };
    final rawAssoc = doc['associatedClinics'];
    for (final item in DoctorModel.parseAssociatedClinics(rawAssoc)) {
      final cname = (item['clinicName'] ?? '').trim();
      final cid = (item['clinicId'] ?? '').trim();
      if (genericPlaceholders.contains(cname.toLowerCase())) continue;
      final key = cid.isNotEmpty ? cid : cname.toLowerCase();
      if (seen.add(key)) out.add(item);
    }
    final primaryName = (doc['clinicName'] ?? '').toString().trim();
    final primaryId = (doc['clinicId'] ?? '').toString().trim();
    if (!genericPlaceholders.contains(primaryName.toLowerCase())) {
      final key = primaryId.isNotEmpty ? primaryId : primaryName.toLowerCase();
      if (seen.add(key)) {
        out.add({
          'clinicId': primaryId,
          'clinicName': primaryName,
          'city': (doc['city'] ?? '').toString().trim(),
          'pincode': (doc['pincode'] ?? '').toString().trim(),
          'clinicAddress': (doc['clinicAddress'] ?? '').toString().trim(),
          'phone': '',
        });
      }
    }
    return out;
  }

  String _clinicNamesLabelForDoctorMap(Map<String, dynamic> doc) {
    final clinics = _resolvedClinicsForDoctorMap(doc);
    if (clinics.isEmpty) return 'Clinic information not available';
    return clinics.map((c) => c['clinicName'] ?? '').where((s) => s.isNotEmpty).join(', ');
  }

  List<Map<String, dynamic>> _filterClinicScopedDoctors(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return List<Map<String, dynamic>>.from(_clinicScopedDoctors);
    return _clinicScopedDoctors.where((d) {
      final haystack = [
        d['name'],
        d['specialty'],
        d['qualification'],
        d['clinicName'],
        d['city'],
        d['pincode'],
        d['clinicAddress'],
      ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
      return haystack.contains(q);
    }).toList();
  }

  Future<void> _runDestinationSearch(String rawQuery) async {
    if (_destinationMode == 'doctor') {
      if (!mounted) return;
      setState(() {
        _isSearchingDestinations = false;
        _destSearchError = null;
        _doctorDestResults = _filterClinicScopedDoctors(rawQuery);
      });
      return;
    }

    final query = rawQuery.trim();
    if (query.isEmpty) {
      if (!mounted) return;
      setState(() {
        _isSearchingDestinations = false;
        _destSearchError = null;
        _clinicDestResults = [];
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _isSearchingDestinations = true;
      _destSearchError = null;
    });

    final res = await ApiService().searchClinicReferralDestinations(
      type: 'clinic',
      query: query,
    );
    if (!mounted) return;
    setState(() {
      _isSearchingDestinations = false;
      _destSearchError = res.error;
      _clinicDestResults = res.clinics;
    });
  }

  void _onDestSearchChanged(String val) {
    _destDebounce?.cancel();
    if (_destinationMode == 'doctor') {
      setState(() {
        _isSearchingDestinations = false;
        _destSearchError = null;
        _doctorDestResults = _filterClinicScopedDoctors(val);
      });
      return;
    }
    final trimmed = val.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _isSearchingDestinations = false;
        _destSearchError = null;
        _clinicDestResults = [];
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
      _isLockedToPreselectedDoctor = false;
      _hasPreselectedClinicForDoctors = false;
      _selectedDestination = null;
      if (mode == 'doctor') {
        _selectedDoctorClinicId = widget.clinicId.trim();
        _selectedDoctorClinicName = widget.clinicName.trim();
        _selectedDoctorClinicLocation = widget.clinicAddress.trim();
      }
      _destSearchCtrl.clear();
      _clinicDestResults = [];
      _doctorDestResults = [];
      _destSearchError = null;
      _submitError = null;
    });
    if (mode == 'doctor') {
      final targetCid = _selectedDoctorClinicId.isNotEmpty
          ? _selectedDoctorClinicId
          : widget.clinicId.trim();
      final targetCname = _selectedDoctorClinicName.isNotEmpty
          ? _selectedDoctorClinicName
          : widget.clinicName.trim();
      _loadDoctorsForSelectedClinic(targetCid, clinicName: targetCname);
    }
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
    if (_destinationMode == 'doctor') {
      final sel = _selectedDestination!;
      if (sel['isDeleted'] == true ||
          sel['isInactive'] == true ||
          sel['isApproved'] == false ||
          sel['isAvailable'] == false) {
        setState(() => _submitError = 'Selected doctor is currently unavailable for referrals. Please choose another doctor.');
        return;
      }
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
          : (_selectedDoctorClinicId.isNotEmpty
              ? _selectedDoctorClinicId
              : (dest['clinicId'] ?? '').toString().trim());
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
          doctorClinicName: (!isClinicDest && _selectedDoctorClinicName.trim().isNotEmpty)
              ? _selectedDoctorClinicName.trim()
              : (dest['clinicName'] ?? '').toString().trim(),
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
                              final isSelected = SelectionToggleHelper.isSameSelection<Map<String, dynamic>>(
                                current: _selectedPatient,
                                candidate: p,
                                idOf: (m) => (m['id'] ?? m['patientId'] ?? '').toString(),
                              );
                              final shortPid = pid.length > 10 ? pid.substring(0, 10) : pid;

                              return InkWell(
                                key: Key('clinic_refer_patient_item_$pid'),
                                onTap: () => setState(() {
                                  _selectedPatient = SelectionToggleHelper.toggleSingle<Map<String, dynamic>>(
                                    current: _selectedPatient,
                                    tapped: p,
                                    idOf: (m) => (m['id'] ?? m['patientId'] ?? '').toString(),
                                  );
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
                      if (_destinationMode == 'doctor' &&
                          _isLockedToPreselectedDoctor &&
                          _selectedDestination != null) ...[
                        () {
                          final lockedDoc = _selectedDestination!;
                          final docClinics = _resolvedClinicsForDoctorMap(lockedDoc);
                          final docName = (lockedDoc['name'] ?? 'Doctor').toString().trim();
                          final docSpec = [
                            (lockedDoc['specialty'] ?? '').toString().trim(),
                            (lockedDoc['qualification'] ?? '').toString().trim(),
                          ].where((s) => s.isNotEmpty).join(' • ');
                          final docLoc = [
                            (lockedDoc['clinicAddress'] ?? '').toString().trim(),
                            (lockedDoc['city'] ?? '').toString().trim(),
                          ].where((s) => s.isNotEmpty).join(', ');
                          final isUnavailable = lockedDoc['isDeleted'] == true ||
                              lockedDoc['isInactive'] == true ||
                              lockedDoc['isApproved'] == false ||
                              lockedDoc['isAvailable'] == false;
                          final selectedKey = docClinics.any((c) => (c['clinicId'] ?? '') == _selectedDoctorClinicId)
                              ? _selectedDoctorClinicId
                              : (docClinics.isNotEmpty ? (docClinics.first['clinicId'] ?? '') : '');

                          return InkWell(
                            key: const Key('clinic_refer_selected_doctor_tap_deselect'),
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              setState(() {
                                _isLockedToPreselectedDoctor = false;
                                _selectedDestination = null;
                                _submitError = null;
                                _destSearchCtrl.clear();
                              });
                              final cid = _selectedDoctorClinicId.isNotEmpty
                                  ? _selectedDoctorClinicId
                                  : widget.clinicId.trim();
                              final cname = _selectedDoctorClinicName.isNotEmpty
                                  ? _selectedDoctorClinicName
                                  : widget.clinicName.trim();
                              _loadDoctorsForSelectedClinic(cid, clinicName: cname);
                            },
                            child: Container(
                            key: const Key('clinic_refer_selected_doctor_only_card'),
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isUnavailable ? AppTheme.gsRed : AppTheme.gsNavy,
                                width: 1.5,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Selected Doctor',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      key: const Key('clinic_refer_change_doctor_btn'),
                                      onPressed: () {
                                        setState(() {
                                          _isLockedToPreselectedDoctor = false;
                                          _selectedDestination = null;
                                        });
                                        final cid = _selectedDoctorClinicId.isNotEmpty
                                            ? _selectedDoctorClinicId
                                            : widget.clinicId.trim();
                                        final cname = _selectedDoctorClinicName.isNotEmpty
                                            ? _selectedDoctorClinicName
                                            : widget.clinicName.trim();
                                        _loadDoctorsForSelectedClinic(cid, clinicName: cname);
                                      },
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppTheme.gsNavy,
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        minimumSize: Size.zero,
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const Text(
                                        'Change Doctor',
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  docName,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                if (docSpec.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    docSpec,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 4),
                                if (docClinics.isEmpty)
                                  const Text(
                                    'Clinic information not available',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontStyle: FontStyle.italic,
                                      color: Color(0xFF64748B),
                                    ),
                                  )
                                else
                                  ...docClinics.map(
                                    (c) => Padding(
                                      padding: const EdgeInsets.only(bottom: 2),
                                      child: Text(
                                        'Clinic: ${c['clinicName'] ?? ''}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (docLoc.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    docLoc,
                                    style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                  ),
                                ],
                                if (isUnavailable) ...[
                                  const SizedBox(height: 8),
                                  _buildInfoBanner(
                                    'This doctor is currently unavailable for referrals. Tap Change Doctor to select another doctor.',
                                    isError: true,
                                  ),
                                ],
                                if (docClinics.length > 1) ...[
                                  const SizedBox(height: 10),
                                  DropdownButtonFormField<String>(
                                    key: const Key('clinic_refer_multi_clinic_dropdown'),
                                    initialValue: selectedKey.isNotEmpty ? selectedKey : null,
                                    isExpanded: true,
                                    decoration: InputDecoration(
                                      labelText: 'Select clinic for this doctor',
                                      prefixIcon: const Icon(Icons.local_hospital_outlined, size: 19, color: Color(0xFF64748B)),
                                      filled: true,
                                      fillColor: const Color(0xFFF8FAFC),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(14),
                                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(14),
                                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                      ),
                                    ),
                                    items: docClinics.map((c) {
                                      final cid = (c['clinicId'] ?? '').trim();
                                      final cname = (c['clinicName'] ?? 'Clinic').trim();
                                      return DropdownMenuItem<String>(
                                        value: cid,
                                        child: Text(
                                          cname,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                                        ),
                                      );
                                    }).toList(),
                                    onChanged: (newCid) {
                                      if (newCid == null || newCid.isEmpty) return;
                                      final picked = docClinics.where((c) => (c['clinicId'] ?? '') == newCid).firstOrNull;
                                      if (picked == null) return;
                                      setState(() {
                                        _selectedDoctorClinicId = newCid;
                                        _selectedDoctorClinicName = (picked['clinicName'] ?? '').trim();
                                      });
                                    },
                                  ),
                                ],
                              ],
                            ),
                            ),
                          );
                        }(),
                      ] else ...[
                      if (_destinationMode == 'doctor') ...[
                        if (_hasPreselectedClinicForDoctors &&
                            _selectedDoctorClinicId.trim().isNotEmpty) ...[
                          Container(
                            key: const Key('clinic_refer_selected_clinic_card'),
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.gsNavy.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppTheme.gsNavy,
                                width: 1.4,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: AppTheme.gsNavy,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(
                                    Icons.local_hospital_rounded,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Selected Clinic',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        _selectedDoctorClinicName.trim().isNotEmpty
                                            ? _selectedDoctorClinicName.trim()
                                            : 'Selected Clinic',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (_selectedDoctorClinicLocation.trim().isNotEmpty)
                                        Text(
                                          _selectedDoctorClinicLocation.trim(),
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: Color(0xFF64748B),
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  key: const Key('clinic_refer_clear_selected_clinic_btn'),
                                  tooltip: 'Clear selected clinic',
                                  onPressed: () {
                                    setState(() {
                                      _hasPreselectedClinicForDoctors = false;
                                      _selectedDestination = null;
                                      _selectedDoctorClinicId = widget.clinicId.trim();
                                      _selectedDoctorClinicName = widget.clinicName.trim();
                                      _selectedDoctorClinicLocation = widget.clinicAddress.trim();
                                      _destSearchCtrl.clear();
                                    });
                                    _loadDoctorsForSelectedClinic(
                                      widget.clinicId.trim(),
                                      clinicName: widget.clinicName.trim(),
                                    );
                                  },
                                  icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                        ],
                        () {
                          final filterClinics = _eligibleDoctorFilterClinics();
                          final selectedValue = filterClinics.any((c) => c.id == _selectedDoctorClinicId)
                              ? _selectedDoctorClinicId
                              : (filterClinics.isNotEmpty ? filterClinics.first.id : null);
                          return DropdownButtonFormField<String>(
                            key: const Key('clinic_refer_doctor_clinic_dropdown'),
                            initialValue: selectedValue,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: 'Clinic',
                              prefixIcon: const Icon(Icons.local_hospital_outlined, size: 19, color: Color(0xFF64748B)),
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                              ),
                            ),
                            items: filterClinics.map((c) {
                              final isOwn = c.id.trim() == widget.clinicId.trim();
                              final label = isOwn
                                  ? '${c.clinicName} (Your Clinic)'
                                  : c.clinicName;
                              return DropdownMenuItem<String>(
                                value: c.id,
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                                ),
                              );
                            }).toList(),
                            onChanged: (newCid) {
                              if (newCid == null || newCid == _selectedDoctorClinicId) return;
                              final picked = filterClinics.where((c) => c.id == newCid).firstOrNull;
                              _hasPreselectedClinicForDoctors = false;
                              _selectedDoctorClinicLocation = picked?.displayAddress ?? '';
                              _destSearchCtrl.clear();
                              _loadDoctorsForSelectedClinic(
                                newCid,
                                clinicName: picked?.clinicName ?? '',
                              );
                            },
                          );
                        }(),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        key: const Key('clinic_refer_dest_search_input'),
                        controller: _destSearchCtrl,
                        onChanged: _onDestSearchChanged,
                        decoration: InputDecoration(
                          hintText: _destinationMode == 'clinic'
                              ? 'Search clinic by name, city, pincode, or address'
                              : 'Filter doctors in selected clinic by name or speciality',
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
                      if (_destinationMode == 'doctor' && _isLoadingClinicDoctors)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                        )
                      else if (_destinationMode == 'doctor' && _clinicDoctorsError != null)
                        _buildInfoBanner(_clinicDoctorsError!, isError: true)
                      else if (_destinationMode == 'doctor' && activeResults.isEmpty)
                        _buildInfoBanner(
                          destQuery.isNotEmpty
                              ? 'No matching eligible doctors found in this clinic.'
                              : 'No doctors available in this clinic.',
                        )
                      else if (_destinationMode == 'clinic' && destQuery.isEmpty && _selectedDestination == null)
                        _buildInfoBanner(
                          'Enter a clinic name, city, pincode, or address to find a destination clinic.',
                        )
                      else if (_destinationMode == 'clinic' && _isSearchingDestinations)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                        )
                      else if (_destinationMode == 'clinic' && _destSearchError != null)
                        _buildInfoBanner(_destSearchError!, isError: true)
                      else if (_destinationMode == 'clinic' && destQuery.isNotEmpty && activeResults.isEmpty)
                        _buildInfoBanner('No matching active clinics found.')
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
                              final isSelected = SelectionToggleHelper.isSameSelection<Map<String, dynamic>>(
                                current: _selectedDestination,
                                candidate: item,
                                idOf: (m) => (m['id'] ?? m['clinicId'] ?? '').toString(),
                              );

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
                                      _clinicNamesLabelForDoctorMap(item),
                                      (item['city'] ?? '').toString().trim(),
                                    ].where((s) => s.isNotEmpty).join(' • ');
                              final contact = isClinic ? (item['phone'] ?? '').toString().trim() : '';

                              return InkWell(
                                key: Key('clinic_refer_dest_item_${_destinationMode}_$itemId'),
                                onTap: () => setState(() {
                                  final next = SelectionToggleHelper.toggleSingle<Map<String, dynamic>>(
                                    current: _selectedDestination,
                                    tapped: item,
                                    idOf: (m) => (m['id'] ?? m['clinicId'] ?? '').toString(),
                                  );
                                  _selectedDestination = next;
                                  if (!isClinic && next != null) {
                                    // Keep associated clinic synced to the tapped doctor (no stale leak from previous doctor)
                                    final docClinics = _resolvedClinicsForDoctorMap(next);
                                    if (docClinics.isNotEmpty) {
                                      final matchesCurrent = docClinics.any(
                                        (c) => (c['clinicId'] ?? '').trim() == _selectedDoctorClinicId.trim(),
                                      );
                                      if (!matchesCurrent) {
                                        final picked = docClinics.first;
                                        _selectedDoctorClinicId = (picked['clinicId'] ?? '').trim();
                                        _selectedDoctorClinicName = (picked['clinicName'] ?? '').trim();
                                        _selectedDoctorClinicLocation = [
                                          (picked['clinicAddress'] ?? '').trim(),
                                          (picked['city'] ?? '').trim(),
                                        ].where((s) => s.isNotEmpty).join(', ');
                                      }
                                    } else {
                                      _selectedDoctorClinicId = '';
                                      _selectedDoctorClinicName = '';
                                      _selectedDoctorClinicLocation = '';
                                    }
                                  }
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
                      if (_destinationMode == 'doctor' && _selectedDestination != null) ...[
                        () {
                          final docClinics = _resolvedClinicsForDoctorMap(_selectedDestination!);
                          if (docClinics.length <= 1) {
                            if (docClinics.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: _buildInfoBanner('Clinic information not available'),
                              );
                            }
                            return const SizedBox.shrink();
                          }
                          final selectedKey = docClinics.any((c) => (c['clinicId'] ?? '') == _selectedDoctorClinicId)
                              ? _selectedDoctorClinicId
                              : (docClinics.first['clinicId'] ?? '');
                          return Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: DropdownButtonFormField<String>(
                              key: const Key('clinic_refer_multi_clinic_dropdown'),
                              initialValue: selectedKey.isNotEmpty ? selectedKey : null,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Select clinic for this doctor',
                                prefixIcon: const Icon(Icons.local_hospital_outlined, size: 19, color: Color(0xFF64748B)),
                                filled: true,
                                fillColor: const Color(0xFFF8FAFC),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                ),
                              ),
                              items: docClinics.map((c) {
                                final cid = (c['clinicId'] ?? '').trim();
                                final cname = (c['clinicName'] ?? 'Clinic').trim();
                                return DropdownMenuItem<String>(
                                  value: cid,
                                  child: Text(
                                    cname,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                                  ),
                                );
                              }).toList(),
                              onChanged: (newCid) {
                                if (newCid == null || newCid.isEmpty) return;
                                final picked = docClinics.where((c) => (c['clinicId'] ?? '') == newCid).firstOrNull;
                                if (picked == null) return;
                                setState(() {
                                  _selectedDoctorClinicId = newCid;
                                  _selectedDoctorClinicName = (picked['clinicName'] ?? '').trim();
                                });
                              },
                            ),
                          );
                        }(),
                      ],
                      ],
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
                            if (_destinationMode == 'doctor' && _selectedDestination != null)
                              _summaryRow(
                                'Associated Clinic',
                                _selectedDoctorClinicName.trim().isNotEmpty
                                    ? _selectedDoctorClinicName.trim()
                                    : _clinicNamesLabelForDoctorMap(_selectedDestination!),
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
