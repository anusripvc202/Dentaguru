import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/models/referral_model.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/utils/appointment_whatsapp_helper.dart';
import '../../../../core/utils/doctor_search_helper.dart';
import '../../../../core/utils/selection_toggle_helper.dart';
import '../../../../core/utils/record_file_helper.dart';
import '../../../../core/widgets/referral_slot_selector_panel.dart';
import '../widgets/referred_patients_sheet.dart';

/// Refer a Friend Screen designed to match the GS HEALTH reference UI.
/// Supports unified search and referral selection for both Doctors and Clinics.
class ReferAFriendScreen extends StatefulWidget {
  final DoctorModel? preselectedDoctor;
  final ClinicModel? preselectedClinic;

  const ReferAFriendScreen({
    super.key,
    this.preselectedDoctor,
    this.preselectedClinic,
  });

  @override
  State<ReferAFriendScreen> createState() => _ReferAFriendScreenState();
}

class _ReferAFriendScreenState extends State<ReferAFriendScreen> {
  static const String searchPlaceholderText =
      'Search doctor by name, speciality, clinic by pincode and address';

  final PatientProblemService _patientService = PatientProblemService();
  final _formKey = GlobalKey<FormState>();

  // Text Controllers
  final _nameController = TextEditingController();
  final _mobileController = TextEditingController();
  final _searchController = TextEditingController();
  final _noteController = TextEditingController();

  // Focus Nodes
  final _nameFocus = FocusNode();
  final _mobileFocus = FocusNode();
  final _searchFocus = FocusNode();
  final _noteFocus = FocusNode();

  // Doctor, Clinic & Specialty Selection State
  DoctorModel? _selectedDoctor;
  ClinicModel? _selectedClinic;
  String _selectedSpecialty = 'All';
  bool _specialtyAutoSetByDoctor = false;
  String _searchQuery = '';

  // Step 1: Registered Patient B lookup state
  String? _referredPatientId;
  bool _isCheckingPatientMobile = false;
  String? _matchedRegisteredPatientName;

  // Step 3: Doctor Availability & Smart Time Slot Selection State
  final GlobalKey<ReferralSlotSelectorPanelState> _slotPanelKey = GlobalKey<ReferralSlotSelectorPanelState>();
  final GlobalKey _patientSectionKey = GlobalKey();
  final GlobalKey _doctorSectionKey = GlobalKey();
  final GlobalKey _slotSectionKey = GlobalKey();
  final GlobalKey _reviewSectionKey = GlobalKey();
  DateTime _selectedSlotDate = DateTime.now();
  String? _selectedTimeSlot;
  String _selectedConsultationMode = 'In-Person';
  String? _slotConflictWarning;

  // Unified Backend Search State
  Timer? _searchDebounce;
  bool _isSearchingBackend = false;
  String? _searchErrorMessage;
  int _searchRequestEpoch = 0;
  List<DoctorModel> _remoteSearchDoctors = const [];
  List<ClinicModel> _remoteSearchClinics = const [];
  final Map<String, List<String>> _remoteClinicDoctorNames = {};

  // Authoritative Selected-Clinic Doctors State (strictly scoped by clinic ID / clinic_doctors)
  bool _isLoadingClinicDoctors = false;
  String? _clinicDoctorsError;
  int _clinicDoctorsEpoch = 0;
  String? _loadedClinicDoctorsClinicId;
  List<DoctorModel> _remoteClinicDoctors = const [];
  Set<String> _remoteClinicDoctorIds = const {};

  // Attachments State (max 5)
  final List<PickedRecordFile> _attachments = [];
  final ImagePicker _picker = ImagePicker();

  // Submission State
  bool _isSubmitting = false;
  String? _errorMessage;
  bool _isLockedToPreselectedDoctor = false;
  bool _isLockedToPreselectedClinic = false;

  @override
  void initState() {
    super.initState();
    _patientService.addListener(_onServiceChanged);
    _patientService.syncDoctorsFromApi();
    _patientService.syncClinicsFromApi();
    _patientService.syncMyDoctorsFromApi();
    _patientService.syncMyFavouriteClinicsFromApi();

    if (widget.preselectedDoctor != null) {
      _isLockedToPreselectedDoctor = true;
      if (widget.preselectedDoctor!.isAvailable &&
          widget.preselectedDoctor!.isPubliclyEligible) {
        _selectedDoctor = widget.preselectedDoctor;
        _selectedClinic = null;
        _selectedConsultationMode = _selectedDoctor!.supportsInPersonConsultation ? 'In-Person' : 'Online';
      } else {
        _selectedDoctor = null;
        _selectedClinic = null;
        _errorMessage = 'Selected doctor is currently unavailable for referrals.';
      }
    } else if (widget.preselectedClinic != null) {
      _isLockedToPreselectedClinic = true;
      _selectedClinic = widget.preselectedClinic;
      _selectedDoctor = null;
      _loadDoctorsForSelectedClinic(widget.preselectedClinic!);
    } else {
      _selectedDoctor = null;
      _selectedClinic = null;
    }

    _searchController.addListener(_onSearchChanged);
    _mobileController.addListener(_onMobileChanged);
  }

  void _onMobileChanged() {
    final digits = _mobileController.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 10 && !_isCheckingPatientMobile) {
      _lookupReferredPatientByMobile(digits);
    } else if (digits.length < 10 && (_referredPatientId != null || _matchedRegisteredPatientName != null)) {
      setState(() {
        _referredPatientId = null;
        _matchedRegisteredPatientName = null;
      });
    }
  }

  Future<void> _lookupReferredPatientByMobile(String clean10) async {
    if (!mounted) return;
    setState(() => _isCheckingPatientMobile = true);
    try {
      final res = await ApiService().checkPatientExistsByMobile(clean10);
      if (!mounted) return;
      if (res['exists'] == true && res['patient'] is Map) {
        final p = Map<String, dynamic>.from(res['patient'] as Map);
        final pName = (p['name'] ?? '').toString().trim();
        final pId = (p['id'] ?? '').toString().trim();
        setState(() {
          _isCheckingPatientMobile = false;
          _referredPatientId = pId.isNotEmpty ? pId : null;
          _matchedRegisteredPatientName = pName.isNotEmpty ? pName : null;
          if (_nameController.text.trim().isEmpty && pName.isNotEmpty) {
            _nameController.text = pName;
          }
        });
      } else {
        setState(() {
          _isCheckingPatientMobile = false;
          _referredPatientId = null;
          _matchedRegisteredPatientName = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isCheckingPatientMobile = false);
      }
    }
  }

  String _canonicalClinicKey(ClinicModel clinic) {
    final id = clinic.id.trim();
    if (id.isNotEmpty) return id;
    return clinic.userId.trim();
  }

  /// Strictly matches a doctor to a clinic using IDs (`clinicId` / `associatedClinics`
  /// / authoritative `fetchClinicDentists` junction IDs). Never matches solely by
  /// clinic name or specialty.
  bool _isDoctorAssociatedWithClinic(
    DoctorModel doc,
    ClinicModel clinic, {
    Set<String>? verifiedClinicDoctorIds,
  }) {
    final targetIds = <String>{
      if (clinic.id.trim().isNotEmpty) clinic.id.trim(),
      if (clinic.userId.trim().isNotEmpty) clinic.userId.trim(),
    };
    if (targetIds.isEmpty) return false;

    final docId = doc.id.trim();
    if (verifiedClinicDoctorIds != null &&
        docId.isNotEmpty &&
        verifiedClinicDoctorIds.contains(docId)) {
      return true;
    }

    final primaryClinicId = doc.clinicId.trim();
    if (primaryClinicId.isNotEmpty && targetIds.contains(primaryClinicId)) {
      return true;
    }

    for (final ac in doc.associatedClinics) {
      final acId = (ac['clinicId'] ?? ac['clinic_id'] ?? '').trim();
      if (acId.isNotEmpty && targetIds.contains(acId)) {
        return true;
      }
    }
    return false;
  }

  void _resetSelectedClinicDoctorsState() {
    _clinicDoctorsEpoch++;
    _isLoadingClinicDoctors = false;
    _clinicDoctorsError = null;
    _loadedClinicDoctorsClinicId = null;
    _remoteClinicDoctors = const [];
    _remoteClinicDoctorIds = const {};
  }

  Future<void> _loadDoctorsForSelectedClinic(ClinicModel clinic) async {
    final clinicKey = _canonicalClinicKey(clinic);
    if (clinicKey.isEmpty) {
      if (mounted) {
        setState(() => _resetSelectedClinicDoctorsState());
      }
      return;
    }

    final int reqEpoch = ++_clinicDoctorsEpoch;
    if (mounted) {
      setState(() {
        _isLoadingClinicDoctors = true;
        _clinicDoctorsError = null;
        _loadedClinicDoctorsClinicId = null;
        _remoteClinicDoctors = const [];
        _remoteClinicDoctorIds = const {};
      });
    }

    try {
      final api = ApiService();
      final rawList = await api.fetchClinicDentists(
        clinicKey,
        includeUnavailable: false,
      );
      if (!mounted || reqEpoch != _clinicDoctorsEpoch) return;

      final activeClinic = _selectedClinic;
      if (activeClinic == null || _canonicalClinicKey(activeClinic) != clinicKey) {
        return;
      }

      if (!api.lastFetchClinicDentistsSucceeded) {
        setState(() {
          _isLoadingClinicDoctors = false;
          _loadedClinicDoctorsClinicId = null;
          _remoteClinicDoctors = const [];
          _remoteClinicDoctorIds = const {};
          // Only show an error banner if strict local clinic-ID matching also has no doctors
          final localMatches = _associatedDoctorsForClinic(activeClinic);
          _clinicDoctorsError = localMatches.isEmpty
              ? 'Unable to load doctors for ${activeClinic.clinicName}. Please retry.'
              : null;
        });
        return;
      }

      final parsedDocs = <DoctorModel>[];
      final verifiedIds = <String>{};
      for (final item in rawList) {
        if (item is Map) {
          try {
            final doc = DoctorModel.fromJson(Map<String, dynamic>.from(item));
            if (!doc.isAvailable || !doc.isPubliclyEligible) continue;
            if (doc.id.trim().isNotEmpty) {
              verifiedIds.add(doc.id.trim());
            }
            if (!parsedDocs.any((d) =>
                (doc.id.isNotEmpty && d.id == doc.id) ||
                (doc.userId.isNotEmpty && d.userId == doc.userId))) {
              parsedDocs.add(doc);
            }
          } catch (_) {}
        }
      }

      setState(() {
        _isLoadingClinicDoctors = false;
        _clinicDoctorsError = null;
        _loadedClinicDoctorsClinicId = clinicKey;
        _remoteClinicDoctors = parsedDocs;
        _remoteClinicDoctorIds = verifiedIds;
        // Clear any previously selected doctor who does not belong to the active clinic
        if (_selectedDoctor != null &&
            !_isDoctorAssociatedWithClinic(
              _selectedDoctor!,
              activeClinic,
              verifiedClinicDoctorIds: verifiedIds,
            )) {
          _selectedDoctor = null;
          _selectedTimeSlot = null;
          _slotConflictWarning = null;
        }
      });
    } catch (_) {
      if (!mounted || reqEpoch != _clinicDoctorsEpoch) return;
      final activeClinic = _selectedClinic;
      if (activeClinic == null || _canonicalClinicKey(activeClinic) != clinicKey) {
        return;
      }
      setState(() {
        _isLoadingClinicDoctors = false;
        _loadedClinicDoctorsClinicId = null;
        _remoteClinicDoctors = const [];
        _remoteClinicDoctorIds = const {};
        final localMatches = _associatedDoctorsForClinic(activeClinic);
        _clinicDoctorsError = localMatches.isEmpty
            ? 'Unable to load doctors for ${activeClinic.clinicName}. Please retry.'
            : null;
      });
    }
  }

  void _selectClinic(ClinicModel clinic) {
    final nextClinic = SelectionToggleHelper.toggleSingle<ClinicModel>(
      current: _selectedClinic,
      tapped: clinic,
      idOf: _canonicalClinicKey,
    );
    if (nextClinic == null) {
      setState(() {
        _selectedClinic = null;
        _selectedDoctor = null;
        _selectedTimeSlot = null;
        _slotConflictWarning = null;
        _resetSelectedClinicDoctorsState();
        if (_specialtyAutoSetByDoctor) {
          _selectedSpecialty = 'All';
          _specialtyAutoSetByDoctor = false;
        }
      });
      return;
    }
    final prevKey = _selectedClinic != null ? _canonicalClinicKey(_selectedClinic!) : '';
    final nextKey = _canonicalClinicKey(nextClinic);
    final keepDoctor = _selectedDoctor != null &&
        _isDoctorAssociatedWithClinic(
          _selectedDoctor!,
          clinic,
          verifiedClinicDoctorIds:
              prevKey == nextKey && _loadedClinicDoctorsClinicId == nextKey
                  ? _remoteClinicDoctorIds
                  : null,
        );

    setState(() {
      _selectedClinic = clinic;
      if (!keepDoctor) {
        _selectedDoctor = null;
        _selectedTimeSlot = null;
        _slotConflictWarning = null;
        if (prevKey != nextKey && _specialtyAutoSetByDoctor) {
          _selectedSpecialty = 'All';
          _specialtyAutoSetByDoctor = false;
        }
      }
      _errorMessage = null;
    });

    if (prevKey != nextKey || _loadedClinicDoctorsClinicId != nextKey) {
      _loadDoctorsForSelectedClinic(clinic);
    }

    final activeQuery = _searchController.text.trim();
    if (activeQuery.isNotEmpty) {
      _performBackendSearch(activeQuery);
    }
  }

  List<DoctorModel> _associatedDoctorsForClinic(ClinicModel clinic) {
    final clinicKey = _canonicalClinicKey(clinic);
    final hasVerifiedRemote =
        clinicKey.isNotEmpty && _loadedClinicDoctorsClinicId == clinicKey;
    final verifiedIds = hasVerifiedRemote ? _remoteClinicDoctorIds : null;

    final matched = <DoctorModel>[];
    void addIfEligibleAndUnique(DoctorModel doc) {
      if (!doc.isAvailable || !doc.isPubliclyEligible) return;
      final alreadyIn = matched.any((d) =>
          (doc.id.isNotEmpty && d.id == doc.id) ||
          (doc.userId.isNotEmpty && d.userId == doc.userId));
      if (!alreadyIn) {
        matched.add(doc);
      }
    }

    // 1. Authoritative backend clinic_doctors / clinic_id records for this clinic
    if (hasVerifiedRemote) {
      for (final doc in _remoteClinicDoctors) {
        addIfEligibleAndUnique(doc);
      }
    }

    // 2. Local doctors strictly matched by clinic ID / associatedClinics / verified junction IDs
    final localPool = <DoctorModel>[
      ..._patientService.myDoctors,
      ..._patientService.availableDoctors,
    ];
    for (final doc in localPool) {
      if (_isDoctorAssociatedWithClinic(
        doc,
        clinic,
        verifiedClinicDoctorIds: verifiedIds,
      )) {
        addIfEligibleAndUnique(doc);
      }
    }
    return matched;
  }

  String _formatYmd(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  void _scrollToSection(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
    }
  }

  void _onSearchChanged() {
    final nextQuery = _searchController.text.trim().toLowerCase();
    if (nextQuery == _searchQuery) return;
    _searchDebounce?.cancel();
    final int scheduledEpoch = ++_searchRequestEpoch;
    setState(() {
      _searchQuery = nextQuery;
      _searchErrorMessage = null;
      if (nextQuery.isEmpty) {
        _isSearchingBackend = false;
        _remoteSearchDoctors = const [];
        _remoteSearchClinics = const [];
        _remoteClinicDoctorNames.clear();
      } else {
        _isSearchingBackend = true;
      }
    });

    if (nextQuery.isNotEmpty) {
      _searchDebounce = Timer(const Duration(milliseconds: 220), () {
        if (mounted && scheduledEpoch == _searchRequestEpoch) {
          _performBackendSearch(nextQuery, expectedEpoch: scheduledEpoch);
        }
      });
    }
  }

  Future<void> _performBackendSearch(String query, {int? expectedEpoch}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final reqEpoch = expectedEpoch ?? ++_searchRequestEpoch;
    if (mounted) {
      setState(() {
        _isSearchingBackend = true;
        _searchErrorMessage = null;
      });
    }

    try {
      final res = await ApiService().searchReferralTargets(
        query: trimmed,
        specialty: _selectedSpecialty == 'All' ? '' : _selectedSpecialty,
      );
      if (!mounted || reqEpoch != _searchRequestEpoch) return;

      if (res['success'] == true) {
        final rawDocs = res['doctors'] is List ? res['doctors'] as List : const [];
        final rawClinics = res['clinics'] is List ? res['clinics'] as List : const [];

        final parsedDocs = <DoctorModel>[];
        for (final item in rawDocs) {
          if (item is Map) {
            try {
              parsedDocs.add(DoctorModel.fromJson(Map<String, dynamic>.from(item)));
            } catch (_) {}
          }
        }

        final parsedClinics = <ClinicModel>[];
        final assocNames = <String, List<String>>{};
        for (final item in rawClinics) {
          if (item is Map) {
            try {
              final map = Map<String, dynamic>.from(item);
              final clinic = ClinicModel.fromJson(map);
              parsedClinics.add(clinic);
              if (map['associatedDoctors'] is List) {
                final names = (map['associatedDoctors'] as List)
                    .whereType<Map>()
                    .map((d) {
                      final n = (d['name'] ?? '').toString().trim();
                      final s = (d['specialty'] ?? '').toString().trim();
                      return n.isEmpty ? '' : (s.isNotEmpty ? '$n ($s)' : n);
                    })
                    .where((s) => s.isNotEmpty)
                    .toList();
                if (names.isNotEmpty && clinic.id.isNotEmpty) {
                  assocNames[clinic.id] = names;
                }
              }
            } catch (_) {}
          }
        }

        setState(() {
          _isSearchingBackend = false;
          _searchErrorMessage = null;
          _remoteSearchDoctors = parsedDocs;
          _remoteSearchClinics = parsedClinics;
          _remoteClinicDoctorNames
            ..clear()
            ..addAll(assocNames);
        });
      } else {
        setState(() {
          _isSearchingBackend = false;
          _remoteSearchDoctors = const [];
          _remoteSearchClinics = const [];
          _remoteClinicDoctorNames.clear();
          // Only show an error banner if local directory also has zero matches
          final localHasMatches = _getLocalFilteredDoctors().isNotEmpty || _getLocalFilteredClinics().isNotEmpty;
          _searchErrorMessage = localHasMatches
              ? null
              : (res['message']?.toString() ?? 'Could not complete live search. Please retry.');
        });
      }
    } catch (_) {
      if (!mounted || reqEpoch != _searchRequestEpoch) return;
      final localHasMatches = _getLocalFilteredDoctors().isNotEmpty || _getLocalFilteredClinics().isNotEmpty;
      setState(() {
        _isSearchingBackend = false;
        _remoteSearchDoctors = const [];
        _remoteSearchClinics = const [];
        _remoteClinicDoctorNames.clear();
        _searchErrorMessage = localHasMatches
            ? null
            : 'Unable to reach search service. Please check your connection and try again.';
      });
    }
  }

  void _onServiceChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    _clinicDoctorsEpoch++;
    _searchDebounce?.cancel();
    _mobileController.removeListener(_onMobileChanged);
    _patientService.removeListener(_onServiceChanged);
    _nameController.dispose();
    _mobileController.dispose();
    _searchController.dispose();
    _noteController.dispose();
    _nameFocus.dispose();
    _mobileFocus.dispose();
    _searchFocus.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  bool _isClinicPubliclyEligible(ClinicModel c) {
    if (!c.verified) return false;
    final st = c.verificationStatus.trim().toUpperCase();
    return st != 'PENDING' &&
        st != 'PENDING_VERIFICATION' &&
        st != 'REJECTED' &&
        st != 'SUSPENDED' &&
        st != 'INACTIVE' &&
        st != 'DISABLED' &&
        st != 'DELETED';
  }

  List<DoctorModel> _getLocalFilteredDoctors() {
    final activeClinic = _selectedClinic;
    final List<DoctorModel> orderedDocs;

    if (_isLockedToPreselectedDoctor && _selectedClinic == null) {
      if (_selectedDoctor != null &&
          _selectedDoctor!.isAvailable &&
          _selectedDoctor!.isPubliclyEligible) {
        return <DoctorModel>[_selectedDoctor!];
      }
      return const <DoctorModel>[];
    }

    if (activeClinic != null) {
      // Strictly restrict to doctors associated with the selected clinic
      // (never include unrelated global doctors or favourites from other clinics).
      orderedDocs = _associatedDoctorsForClinic(activeClinic);
    } else {
      final allDocs = _patientService.availableDoctors
          .where((d) => d.isAvailable && d.isPubliclyEligible)
          .toList();
      final favDocs = _patientService.myDoctors
          .where((d) => d.isAvailable && d.isPubliclyEligible)
          .toList();

      orderedDocs = <DoctorModel>[];
      if (widget.preselectedDoctor != null &&
          widget.preselectedDoctor!.isAvailable &&
          widget.preselectedDoctor!.isPubliclyEligible) {
        orderedDocs.add(widget.preselectedDoctor!);
      }
      for (final doc in favDocs) {
        if (!orderedDocs.any((d) => d.id == doc.id || (d.name == doc.name && d.clinicName == doc.clinicName))) {
          orderedDocs.add(doc);
        }
      }
      for (final doc in allDocs) {
        if (!orderedDocs.any((d) => d.id == doc.id || (d.name == doc.name && d.clinicName == doc.clinicName))) {
          orderedDocs.add(doc);
        }
      }
    }

    final specialtyFiltered = _selectedSpecialty == 'All'
        ? orderedDocs
        : orderedDocs.where((doc) {
            return MedicalSpecialtyModel.matchesSpecialtyFilter(
              doc.specialty,
              _selectedSpecialty,
              specialties: _patientService.specialties,
            );
          }).toList();

    final rawQuery = _searchController.text.trim();
    if (rawQuery.isEmpty) {
      return specialtyFiltered;
    }

    return specialtyFiltered
        .where((doc) => DoctorSearchHelper.matchesDoctorModel(doc, rawQuery))
        .toList();
  }

  List<DoctorModel> _getFilteredDoctors() {
    final activeClinic = _selectedClinic;
    final activeClinicKey = activeClinic != null ? _canonicalClinicKey(activeClinic) : '';
    final verifiedIds = (activeClinic != null && _loadedClinicDoctorsClinicId == activeClinicKey)
        ? _remoteClinicDoctorIds
        : null;

    final rawQuery = _searchController.text.trim();
    final merged = List<DoctorModel>.from(_getLocalFilteredDoctors());
    if (_isLockedToPreselectedDoctor && _selectedClinic == null) {
      return merged;
    }
    if (_searchQuery.isNotEmpty && _remoteSearchDoctors.isNotEmpty) {
      for (final rDoc in _remoteSearchDoctors) {
        if (!rDoc.isAvailable || !rDoc.isPubliclyEligible) continue;
        // When a clinic is selected, remote search doctors MUST belong to that clinic
        // AND match the current search query.
        if (activeClinic != null) {
          if (!_isDoctorAssociatedWithClinic(
            rDoc,
            activeClinic,
            verifiedClinicDoctorIds: verifiedIds,
          )) {
            continue;
          }
          if (rawQuery.isNotEmpty && !DoctorSearchHelper.matchesDoctorModel(rDoc, rawQuery)) {
            continue;
          }
        }
        if (_selectedSpecialty != 'All' &&
            !MedicalSpecialtyModel.matchesSpecialtyFilter(
              rDoc.specialty,
              _selectedSpecialty,
              specialties: _patientService.specialties,
            )) {
          continue;
        }
        final alreadyIn = merged.any(
          (d) => (rDoc.id.isNotEmpty && d.id == rDoc.id) ||
              (d.name.toLowerCase() == rDoc.name.toLowerCase() &&
                  d.clinicName.toLowerCase() == rDoc.clinicName.toLowerCase()),
        );
        if (!alreadyIn) {
          merged.add(rDoc);
        }
      }
    }
    return merged;
  }

  List<ClinicModel> _getLocalFilteredClinics() {
    if (_isLockedToPreselectedClinic && _selectedClinic != null) {
      return <ClinicModel>[_selectedClinic!];
    }
    final favClinics = _patientService.myFavouriteClinics.where(_isClinicPubliclyEligible).toList();
    final allClinics = _patientService.allClinics.where(_isClinicPubliclyEligible).toList();

    final ordered = <ClinicModel>[];
    if (widget.preselectedClinic != null && _isClinicPubliclyEligible(widget.preselectedClinic!)) {
      ordered.add(widget.preselectedClinic!);
    }
    for (final c in favClinics) {
      if (!ordered.any((x) => x.id == c.id)) ordered.add(c);
    }
    for (final c in allClinics) {
      if (!ordered.any((x) => x.id == c.id)) ordered.add(c);
    }

    final specialtyFiltered = (_selectedSpecialty == 'All' || (_selectedClinic != null && _searchQuery.isEmpty))
        ? ordered
        : ordered.where((clinic) {
            final docs = _patientService.getDoctorsForClinic(clinic);
            final matchesDocSpec = docs.any((d) => MedicalSpecialtyModel.matchesSpecialtyFilter(
                  d.specialty,
                  _selectedSpecialty,
                  specialties: _patientService.specialties,
                ));
            final matchesService = clinic.services.any(
              (s) => s.toLowerCase().contains(_selectedSpecialty.toLowerCase()),
            );
            return matchesDocSpec || matchesService;
          }).toList();

    final rawQuery = _searchController.text.trim();
    if (rawQuery.isEmpty) {
      return specialtyFiltered;
    }

    return specialtyFiltered.where((clinic) {
      final docs = _patientService.getDoctorsForClinic(clinic);
      return DoctorSearchHelper.matchesClinicModel(
        clinic,
        rawQuery,
        associatedDoctors: docs,
      );
    }).toList();
  }

  List<ClinicModel> _getFilteredClinics() {
    if (_isLockedToPreselectedClinic && _selectedClinic != null) {
      return <ClinicModel>[_selectedClinic!];
    }
    final merged = List<ClinicModel>.from(_getLocalFilteredClinics());
    if (_searchQuery.isNotEmpty && _remoteSearchClinics.isNotEmpty) {
      for (final rClinic in _remoteSearchClinics) {
        if (!_isClinicPubliclyEligible(rClinic)) continue;
        final alreadyIn = merged.any(
          (c) => (rClinic.id.isNotEmpty && c.id == rClinic.id) ||
              c.clinicName.toLowerCase() == rClinic.clinicName.toLowerCase(),
        );
        if (!alreadyIn) {
          merged.add(rClinic);
        }
      }
    }
    return merged;
  }

  List<String> _associatedDoctorLabelsForClinic(ClinicModel clinic) {
    final docs = _associatedDoctorsForClinic(clinic);
    if (docs.isNotEmpty) {
      return docs
          .map((d) => d.specialty.trim().isNotEmpty ? '${d.name} (${d.specialty})' : d.name)
          .toList();
    }
    return _remoteClinicDoctorNames[clinic.id] ?? const [];
  }

  List<String> _availableSpecialtyFilters() {
    return MedicalSpecialtyModel.sortSpecialtiesAlphabetically(
      <String>[
        'All',
        ...MedicalSpecialtyModel.coreInitialSpecialties,
        ...MedicalSpecialtyModel.buildCanonicalDoctorSpecialties(
          activeSpecialtyNames: _patientService.activeSpecialtyNames,
          extraSpecialties: _patientService.specialties
              .where((s) => s.isActive)
              .map((s) => s.name),
        ),
      ],
      pinFirst: 'All',
    );
  }

  bool _isDoctorFavourite(DoctorModel doc) {
    return _patientService.myDoctors.any(
      (d) => d.id == doc.id || (d.name.isNotEmpty && d.name.toLowerCase() == doc.name.toLowerCase()),
    );
  }

  // ─────────────────────────────────────────────
  // ATTACHMENT PICKERS (Gallery, Camera, PDF)
  // ─────────────────────────────────────────────
  Future<void> _pickFromGallery() async {
    if (_attachments.length >= 5) {
      _showLimitReachedMessage();
      return;
    }
    try {
      final XFile? image = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (image != null) {
        await _processAndAddFile(image);
      }
    } catch (e) {
      _showErrorSnackBar('Failed to select image from gallery: $e');
    }
  }

  Future<void> _pickFromCamera() async {
    if (_attachments.length >= 5) {
      _showLimitReachedMessage();
      return;
    }
    try {
      final XFile? photo = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (photo != null) {
        await _processAndAddFile(photo);
      }
    } catch (e) {
      _showErrorSnackBar('Failed to capture photo with camera: $e');
    }
  }

  Future<void> _pickPdf() async {
    if (_attachments.length >= 5) {
      _showLimitReachedMessage();
      return;
    }
    try {
      final file = await RecordFileHelper.pickRecordFile();
      if (!mounted) return;
      if (file != null) {
        final validationError = RecordFileHelper.validatePickedFile(file);
        if (validationError != null) {
          _showErrorSnackBar(validationError);
          return;
        }
        setState(() {
          _attachments.add(file);
        });
      }
    } catch (e) {
      _showErrorSnackBar('Failed to select PDF document: $e');
    }
  }

  Future<void> _processAndAddFile(XFile file) async {
    final bytes = await file.readAsBytes();
    final name = file.name;
    final size = bytes.length;
    final ext = RecordFileHelper.extractExtension(name, mimeType: file.mimeType);

    if (size > RecordFileHelper.maxFileSizeBytes) {
      _showErrorSnackBar('File size exceeds the 20 MB limit.');
      return;
    }

    final picked = PickedRecordFile(
      name: name,
      extension: ext.isNotEmpty ? ext : 'JPG',
      mimeType: file.mimeType ?? 'image/jpeg',
      sizeBytes: size,
      bytes: bytes,
    );

    setState(() {
      _attachments.add(picked);
    });
  }

  void _removeAttachment(int index) {
    if (index >= 0 && index < _attachments.length) {
      setState(() {
        _attachments.removeAt(index);
      });
    }
  }

  void _showLimitReachedMessage() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Maximum 5 attachments allowed per referral.'),
        backgroundColor: AppTheme.gsNavy,
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppTheme.gsRed,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // SUBMIT REFERRAL
  // ─────────────────────────────────────────────
  Future<void> _handleSendReferral() async {
    FocusManager.instance.primaryFocus?.unfocus();

    if (_isSubmitting) return;

    if (!_formKey.currentState!.validate()) {
      return;
    }

    final friendName = _nameController.text.trim();
    final friendMobile = _mobileController.text.trim();
    final note = _noteController.text.trim();
    final selectedDoc = _selectedDoctor;
    final selectedClinic = _selectedClinic;
    final resolvedSpecialty = _selectedSpecialty != 'All'
        ? _selectedSpecialty
        : (selectedDoc != null && selectedDoc.specialty.trim().isNotEmpty
            ? selectedDoc.specialty.trim()
            : 'General Physician / MBBS');

    if (selectedDoc == null && selectedClinic == null && _selectedSpecialty == 'All') {
      setState(() {
        _errorMessage = 'Please select a doctor, a clinic, or a specialty to refer your friend.';
      });
      return;
    }

    final String targetSummaryLabel = selectedDoc != null
        ? 'Doctor: ${selectedDoc.name}'
        : (selectedClinic != null
            ? 'Clinic: ${selectedClinic.clinicName}'
            : 'Doctor: No specific doctor (Match by specialty)');

    // Refresh live availability before opening review & dispatch if a doctor & slot were picked
    if (selectedDoc != null && _selectedTimeSlot != null && _selectedTimeSlot!.trim().isNotEmpty) {
      final freshAvail = await _slotPanelKey.currentState?.refreshAvailability();
      if (!mounted) return;
      if (freshAvail != null) {
        final stillOpen = freshAvail.availableSlots.any(
          (s) => s.trim().toLowerCase() == _selectedTimeSlot!.trim().toLowerCase(),
        );
        if (!stillOpen) {
          setState(() {
            _slotConflictWarning =
                'The previously selected slot ($_selectedTimeSlot) is no longer available. Please choose another available slot.';
            _selectedTimeSlot = null;
          });
          _scrollToSection(_slotSectionKey);
          _showErrorSnackBar('Selected time slot is no longer available. Please pick another slot.');
          return;
        }
      }
    }

    final preferredDateStr = (selectedDoc != null && _selectedTimeSlot != null && _selectedTimeSlot!.trim().isNotEmpty)
        ? _formatYmd(_selectedSlotDate)
        : null;
    final preferredTimeStr = (selectedDoc != null && _selectedTimeSlot != null && _selectedTimeSlot!.trim().isNotEmpty)
        ? _selectedTimeSlot!.trim()
        : null;
    final preferredModeStr = (selectedDoc != null && preferredTimeStr != null)
        ? _selectedConsultationMode
        : null;

    final confirmedResult = await _showReferralConfirmationDialog(
      friendName: friendName,
      friendMobile: friendMobile,
      specialty: resolvedSpecialty,
      targetSummaryLabel: targetSummaryLabel,
      clinicName: selectedClinic?.clinicName ?? selectedDoc?.clinicName ?? '',
      clinicAddress: selectedClinic?.displayAddress ?? selectedDoc?.clinicAddress ?? '',
      preferredDate: preferredDateStr,
      preferredTime: preferredTimeStr,
      consultationMode: preferredModeStr,
      note: note,
    );
    if (confirmedResult == null || !mounted) return;
    final action = confirmedResult['action']?.toString() ?? 'submit';
    if (action == 'edit_doctor') {
      _scrollToSection(_doctorSectionKey);
      return;
    }
    if (action == 'change_slot') {
      _scrollToSection(_slotSectionKey);
      return;
    }
    final bool sendWhatsApp = confirmedResult['sendWhatsApp'] == true;

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _slotConflictWarning = null;
    });

    try {
      final resolvedCity = (selectedDoc?.city ?? '').trim().isNotEmpty
          ? selectedDoc!.city.trim()
          : ((selectedClinic?.city ?? '').trim().isNotEmpty
              ? selectedClinic!.city.trim()
              : (_patientService.currentPatient.city.trim().isNotEmpty
                  ? _patientService.currentPatient.city.trim()
                  : 'Not specified'));
      final resolvedPincode = (selectedDoc?.pincode ?? '').trim().isNotEmpty
          ? selectedDoc!.pincode.trim()
          : ((selectedClinic?.pincode ?? '').trim().isNotEmpty
              ? selectedClinic!.pincode.trim()
              : (_patientService.currentPatient.pincode.trim().isNotEmpty
                  ? _patientService.currentPatient.pincode.trim()
                  : '000000'));
      final resolvedLocation = (selectedDoc?.clinicAddress ?? '').trim().isNotEmpty
          ? selectedDoc!.clinicAddress.trim()
          : ((selectedClinic?.displayAddress ?? '').trim().isNotEmpty
              ? selectedClinic!.displayAddress.trim()
              : ((selectedDoc?.clinicName ?? '').trim().isNotEmpty
                  ? selectedDoc!.clinicName.trim()
                  : ((selectedClinic?.clinicName ?? '').trim().isNotEmpty
                      ? selectedClinic!.clinicName.trim()
                      : resolvedCity)));

      final resolvedClinicId = selectedClinic != null
          ? (selectedClinic.id.isNotEmpty ? selectedClinic.id : selectedClinic.userId)
          : (selectedDoc?.clinicId ?? '');
      final resolvedClinicName = selectedClinic != null
          ? selectedClinic.clinicName
          : selectedDoc?.clinicName;
      final resolvedTargetPhone = selectedClinic != null
          ? selectedClinic.phone
          : selectedDoc?.phone;

      // 1. Submit referral to backend API and Supabase (creates referral request ONLY, never auto-confirms appointment)
      final res = await _patientService.submitPatientReferral(
        referredPatientId: _referredPatientId,
        referredPatientName: friendName,
        referredPatientMobile: friendMobile,
        referredPatientAge: 'Not specified',
        referredPatientGender: 'Not specified',
        referredPatientCity: resolvedCity,
        referredPatientPincode: resolvedPincode,
        referredPatientLocation: resolvedLocation,
        requiredSpecialist: resolvedSpecialty,
        clinicalComplaint: note.isNotEmpty
            ? note
            : (selectedDoc != null
                ? 'Referral consultation with ${selectedDoc.name}'
                : (selectedClinic != null
                    ? 'Clinic referral to ${selectedClinic.clinicName}'
                    : '$resolvedSpecialty referral request')),
        doctorId: selectedDoc == null
            ? ''
            : (selectedDoc.id.isNotEmpty ? selectedDoc.id : selectedDoc.userId),
        clinicId: resolvedClinicId,
        doctorName: selectedDoc?.name,
        doctorClinicName: resolvedClinicName,
        doctorLocation: resolvedLocation,
        doctorCity: resolvedCity,
        doctorPincode: resolvedPincode,
        doctorPhone: resolvedTargetPhone,
        preferredDate: preferredDateStr,
        preferredTime: preferredTimeStr,
        consultationMode: preferredModeStr,
        sendWhatsApp: sendWhatsApp,
        whatsappConsent: sendWhatsApp,
      );

      // 2. If attachments are present, upload them securely & link to the created referral ID
      final failedAttachments = <String>[];
      if (_attachments.isNotEmpty && res['success'] == true) {
        final sessionUserId = SessionService().currentSession?.userId.trim() ?? '';
        final patientId = _patientService.currentPatient.id.trim().isNotEmpty
            ? _patientService.currentPatient.id.trim()
            : sessionUserId;
        final createdRefId = (res['referral'] is Map
                ? (res['referral']['id'] ?? '').toString()
                : (res['referralId'] ?? '').toString())
            .trim();
        final targetDocId = selectedDoc != null
            ? (selectedDoc.id.trim().isNotEmpty ? selectedDoc.id.trim() : selectedDoc.userId.trim())
            : '';
        for (final att in _attachments) {
          try {
            final uploadRes = await ApiService().uploadPatientDentalRecord(
              patientId: patientId,
              patientName: friendName,
              title: 'Referral Document: ${att.name}',
              category: att.isPdf ? 'Medical Report' : 'X-Ray / Scan',
              description: 'Attachment for referral (${selectedDoc?.name ?? selectedClinic?.clinicName ?? resolvedSpecialty}). Note: $note',
              doctorId: targetDocId,
              doctorName: selectedDoc?.name ?? '',
              destinationClinicId: resolvedClinicId.trim(),
              hospitalOrLabName: (resolvedClinicName ?? '').trim(),
              referralId: createdRefId,
              fileName: att.name,
              fileType: att.extension,
              fileSize: att.sizeBytes,
              fileBytes: att.bytes,
              mimeType: att.mimeType,
            );
            if (uploadRes['success'] != true) {
              failedAttachments.add(att.name);
            }
          } catch (e) {
            failedAttachments.add(att.name);
            debugPrint('Referral attachment upload notice: $e');
          }
        }
      }
      if (failedAttachments.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Referral sent, but ${failedAttachments.length} attachment(s) could not be uploaded (${failedAttachments.join(', ')}).',
            ),
            backgroundColor: const Color(0xFFB45309),
          ),
        );
      }

      if (!mounted) return;
      setState(() => _isSubmitting = false);

      if (res['success'] == true) {
        PatientReferral? createdRef;
        if (res['referral'] is Map) {
          try {
            createdRef = PatientReferral.fromJson(Map<String, dynamic>.from(res['referral'] as Map));
          } catch (_) {}
        }
        // Resolve the REFERRED patient's mobile strictly (never use referrer's phone).
        final referredPatientPhone = (createdRef?.referredPatientMobile.trim().isNotEmpty == true)
            ? createdRef!.referredPatientMobile.trim()
            : friendMobile.trim();
        final resolvedReferrerName = (createdRef != null &&
                createdRef.displayReferrerName.trim().isNotEmpty &&
                createdRef.displayReferrerName.trim().toLowerCase() != 'not available')
            ? createdRef.displayReferrerName.trim()
            : (_patientService.currentPatient.name.trim().isNotEmpty
                ? _patientService.currentPatient.name.trim()
                : 'A GS Health member');
        final receiverLabel =
            selectedDoc?.name ?? selectedClinic?.clinicName ?? '$resolvedSpecialty specialist';
        final waMessage = AppointmentWhatsAppHelper.buildReferralWhatsAppMessage(
          patientName: friendName,
          referrerName: resolvedReferrerName,
          doctorName: receiverLabel,
          clinicName: (resolvedClinicName ?? '').trim(),
          clinicLocation: resolvedLocation.trim(),
          specialty: resolvedSpecialty.trim(),
          preferredDate: preferredDateStr ?? '',
          preferredTime: preferredTimeStr ?? '',
          consultationMode: preferredModeStr ?? '',
          referralId: createdRef?.displayReferralId ?? '',
          statusLabel: 'Pending Doctor Acceptance',
        );

        _showSuccessDialog(
          friendName,
          receiverLabel,
          patientMobile: referredPatientPhone,
          whatsappMessage: waMessage,
          referral: createdRef,
          preferredDate: preferredDateStr,
          preferredTime: preferredTimeStr,
          consultationMode: preferredModeStr,
        );
      } else {
        final message = res['message']?.toString() ?? 'Failed to send referral. Please try again.';
        final isSlotConflict = res['conflict'] == true ||
            (res['reason']?.toString().toUpperCase().contains('SLOT') ?? false);
        setState(() {
          _errorMessage = message;
          if (isSlotConflict) {
            _slotConflictWarning = message;
            _selectedTimeSlot = null;
          }
        });
        if (isSlotConflict) {
          _slotPanelKey.currentState?.refreshAvailability();
          _scrollToSection(_slotSectionKey);
        }
        _showErrorSnackBar(message);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Error submitting referral: $e';
      });
      _showErrorSnackBar('Error submitting referral: $e');
    }
  }

  Future<Map<String, dynamic>?> _showReferralConfirmationDialog({
    required String friendName,
    required String friendMobile,
    required String specialty,
    required String targetSummaryLabel,
    required String clinicName,
    required String clinicAddress,
    String? preferredDate,
    String? preferredTime,
    String? consultationMode,
    required String note,
  }) async {
    bool sendWhatsApp = false;
    final referrerName = _patientService.currentPatient.name.trim().isNotEmpty
        ? _patientService.currentPatient.name.trim()
        : 'You (Logged-in Patient)';
    final hasSlot = (preferredDate ?? '').isNotEmpty && (preferredTime ?? '').isNotEmpty;

    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          key: const Key('referral_confirmation_dialog'),
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              const Icon(Icons.assignment_turned_in_rounded, color: AppTheme.gsNavy, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  PatientLocaleService().t('confirm_referral_details'),
                  style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.62, maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildReviewSummaryRow('Referring Patient', referrerName),
                  _buildReviewSummaryRow('Referred Patient', '$friendName (+91 $friendMobile)'),
                  _buildReviewSummaryRow('Specialty', specialty),
                  _buildReviewSummaryRow('Receiving Specialist', targetSummaryLabel.replaceFirst('Doctor: ', '').replaceFirst('Clinic: ', '')),
                  if (clinicName.trim().isNotEmpty)
                    _buildReviewSummaryRow('Clinic', clinicName.trim()),
                  if (clinicAddress.trim().isNotEmpty)
                    _buildReviewSummaryRow('Clinic Address', clinicAddress.trim()),
                  if (hasSlot) ...[
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.gsNavy.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.2)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Preferred Appointment Slot',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '$preferredDate at $preferredTime${(consultationMode ?? '').isNotEmpty ? ' • $consultationMode' : ''}',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'This sends a referral request only. Appointment confirmation happens after the doctor/clinic accepts.',
                            style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (note.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _buildReviewSummaryRow('Note', note),
                  ],
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    key: const Key('referral_confirm_whatsapp_checkbox'),
                    value: sendWhatsApp,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      PatientLocaleService().t('notify_friend_whatsapp'),
                      style: const TextStyle(fontSize: 13),
                    ),
                    onChanged: (val) => setDialogState(() => sendWhatsApp = val ?? false),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('referral_confirm_edit_doctor_button'),
                        onPressed: () => Navigator.of(ctx).pop({'action': 'edit_doctor'}),
                        icon: const Icon(Icons.edit_rounded, size: 15),
                        label: const Text('Edit Selected Doctor', style: TextStyle(fontSize: 12)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.gsNavy,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                      ),
                      if (_selectedDoctor != null)
                        OutlinedButton.icon(
                          key: const Key('referral_confirm_change_slot_button'),
                          onPressed: () => Navigator.of(ctx).pop({'action': 'change_slot'}),
                          icon: const Icon(Icons.schedule_rounded, size: 15),
                          label: const Text('Change Date & Time', style: TextStyle(fontSize: 12)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.gsNavy,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const Key('referral_confirm_cancel_button'),
              onPressed: () => Navigator.of(ctx).pop(null),
              child: Text(PatientLocaleService().t('cancel')),
            ),
            ElevatedButton.icon(
              key: const Key('referral_confirm_submit_button'),
              onPressed: () => Navigator.of(ctx).pop({'action': 'submit', 'sendWhatsApp': sendWhatsApp}),
              icon: const Icon(Icons.send_rounded, size: 16),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
              ),
              label: const Text('Send Referral Request'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReviewSummaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              '$label:',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
            ),
          ),
        ],
      ),
    );
  }

  void _showSuccessDialog(
    String friendName,
    String doctorName, {
    required String patientMobile,
    required String whatsappMessage,
    PatientReferral? referral,
    String? preferredDate,
    String? preferredTime,
    String? consultationMode,
  }) {
    final refId = referral?.displayReferralId ?? '';
    final hasValidPatientPhone =
        AppointmentWhatsAppHelper.formatWhatsAppDigits(patientMobile).isNotEmpty;
    final bool providerDelivered = referral?.whatsappDeliveryConfirmed == true ||
        referral?.whatsappStatus.trim().toLowerCase() == 'delivered';
    bool isOpeningWhatsApp = false;
    bool hasOpenedWhatsApp = false;
    bool autoOpenAttempted = false;
    String? waFeedback;
    bool waIsError = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          Future<void> openReferralWhatsApp() async {
            if (isOpeningWhatsApp) return;
            if (!hasValidPatientPhone) {
              setDialogState(() {
                waIsError = true;
                waFeedback =
                    'Cannot open WhatsApp: referred patient mobile number is missing or invalid.';
              });
              return;
            }
            setDialogState(() {
              isOpeningWhatsApp = true;
              waIsError = false;
              waFeedback = null;
            });
            final launched = await AppointmentWhatsAppHelper.launchDirectWhatsApp(
              patientPhone: patientMobile,
              message: whatsappMessage,
            );
            if (!dialogCtx.mounted) return;
            setDialogState(() {
              isOpeningWhatsApp = false;
              if (launched) {
                hasOpenedWhatsApp = true;
                waIsError = false;
                waFeedback =
                    'WhatsApp opened — please tap Send inside WhatsApp to deliver the referral.';
              } else {
                waIsError = true;
                waFeedback =
                    'Could not open WhatsApp. Ensure WhatsApp is installed and tap below to retry.';
              }
            });
          }

          if (!autoOpenAttempted) {
            autoOpenAttempted = true;
            if (hasValidPatientPhone) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (dialogCtx.mounted) {
                  openReferralWhatsApp();
                }
              });
            } else {
              waIsError = true;
              waFeedback =
                  'Referred patient mobile number is missing or invalid for WhatsApp.';
            }
          }

          return Dialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: AppTheme.gsNavy.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.check_circle_rounded,
                        color: AppTheme.gsNavy,
                        size: 36,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    PatientLocaleService().t('referral_sent_title'),
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textDark,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (refId.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppTheme.gsNavy.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Referral ID: $refId',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    'You have referred $friendName to $doctorName. The receiving doctor/clinic will review and confirm the appointment.',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textMedium,
                      height: 1.4,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if ((preferredDate ?? '').isNotEmpty && (preferredTime ?? '').isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Text(
                        'Preferred Slot: $preferredDate at $preferredTime${(consultationMode ?? '').isNotEmpty ? ' ($consultationMode)' : ''}\nStatus: Pending Doctor Acceptance',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const Key('referral_success_whatsapp_btn'),
                      onPressed: (!hasValidPatientPhone || isOpeningWhatsApp)
                          ? null
                          : openReferralWhatsApp,
                      icon: isOpeningWhatsApp
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.chat_rounded, size: 18, color: Colors.white),
                      label: Text(
                        hasOpenedWhatsApp
                            ? 'Open WhatsApp Again'
                            : 'Send Referral via WhatsApp',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF128C7E),
                        disabledBackgroundColor: const Color(0xFFCBD5E1),
                        foregroundColor: Colors.white,
                        disabledForegroundColor: const Color(0xFF64748B),
                        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        elevation: 0,
                      ),
                    ),
                  ),
                  if (providerDelivered) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'WhatsApp Status: Delivered',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF047857), fontWeight: FontWeight.w600),
                      textAlign: TextAlign.center,
                    ),
                  ] else if (waFeedback != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      waFeedback!,
                      key: const Key('referral_success_whatsapp_feedback'),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: waIsError ? const Color(0xFFB91C1C) : const Color(0xFF0F766E),
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.of(ctx).pop(); // Close dialog
                            Navigator.of(context).pop(); // Back to dashboard
                            ReferredPatientsSheet.show(context);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.gsNavy,
                            side: const BorderSide(color: AppTheme.gsNavy, width: 1.5),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          child: Text(
                            PatientLocaleService().t('my_referrals'),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            Navigator.of(context).pop();
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            elevation: 0,
                          ),
                          child: Text(
                            PatientLocaleService().t('done'),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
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

  @override
  Widget build(BuildContext context) {
    final filteredDoctors = _getFilteredDoctors();
    final filteredClinics = _getFilteredClinics();

    return PatientLocaleScope(
      child: Builder(
        builder: (context) {
          final l10n = context.pl10n;
          return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(
              children: [
                // Top App Bar / Header
                _buildHeader(context),

                // 4-Step Responsive Progress Strip (1 Patient -> 2 Clinic & Doctor -> 3 Date & Time -> 4 Review & Dispatch)
                _buildFourStepProgressHeader(),

                // Scrollable Referral Form
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Subtitle Description
                          Text(
                            l10n.t('refer_friend_subtitle'),
                            style: const TextStyle(
                              fontSize: 14,
                              color: Color(0xFF64748B),
                              height: 1.4,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                          const SizedBox(height: 10),
                          // Referring Patient (Patient A) clarity badge
                          if (_patientService.currentPatient.name.trim().isNotEmpty)
                            Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: AppTheme.gsNavy.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.16)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.person_outline_rounded, size: 16, color: AppTheme.gsNavy),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Referring Patient (You): ${_patientService.currentPatient.name.trim()}',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (_matchedRegisteredPatientName != null && _matchedRegisteredPatientName!.isNotEmpty)
                            Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFECFDF5),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: const Color(0xFFA7F3D0)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.verified_user_rounded, size: 16, color: Color(0xFF047857)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Matched Registered Patient: $_matchedRegisteredPatientName',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF047857)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                      const SizedBox(height: 22),

                      // 1. Friend's Name
                      KeyedSubtree(
                        key: _patientSectionKey,
                        child: _buildSectionLabel(l10n.t('friend_name')),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        key: const ValueKey('referral_friend_name_input'),
                        controller: _nameController,
                        focusNode: _nameFocus,
                        textCapitalization: TextCapitalization.words,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF0F172A),
                        ),
                        decoration: _inputDecoration(hintText: l10n.t('friend_name_hint')),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return l10n.t('required_field_error');
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 20),

                      // 2. Friend's Mobile Number
                      _buildSectionLabel('${l10n.t('friend_phone')} (+91)'),
                      const SizedBox(height: 8),
                      TextFormField(
                        key: const ValueKey('referral_friend_mobile_input'),
                        controller: _mobileController,
                        focusNode: _mobileFocus,
                        keyboardType: TextInputType.phone,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(10),
                        ],
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF0F172A),
                          letterSpacing: 0.5,
                        ),
                        decoration: _inputDecoration(hintText: l10n.t('friend_phone_hint')),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return l10n.t('invalid_phone_error');
                          }
                          final digits = val.replaceAll(RegExp(r'[^0-9]'), '');
                          if (digits.length != 10) {
                            return l10n.t('invalid_phone_error');
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 20),

                      // Step 2 Anchor: Specialty, Clinic & Doctor Selection
                      KeyedSubtree(
                        key: _doctorSectionKey,
                        child: _buildSectionLabel('STEP 2 • CLINIC & DOCTOR SELECTION'),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _availableSpecialtyFilters().map((spec) {
                            final selected = _selectedSpecialty == spec;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                key: Key('referral_specialty_chip_$spec'),
                                label: Text(spec == 'All' ? 'All Specialties' : spec),
                                selected: selected,
                                selectedColor: AppTheme.gsNavy,
                                backgroundColor: const Color(0xFFF8FAFC),
                                labelStyle: TextStyle(
                                  fontSize: 12,
                                  fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                                  color: selected ? Colors.white : const Color(0xFF0F172A),
                                ),
                                onSelected: (_) {
                                  setState(() {
                                    _selectedSpecialty = spec;
                                    _specialtyAutoSetByDoctor = false;
                                    _errorMessage = null;
                                  });
                                  final activeQuery = _searchController.text.trim();
                                  if (activeQuery.isNotEmpty) {
                                    _performBackendSearch(activeQuery);
                                  }
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 16),

                      _buildSectionLabel('REFER TO (DOCTOR OR CLINIC)'),
                      const SizedBox(height: 8),

                      if (_isLockedToPreselectedDoctor && _selectedClinic == null) ...[
                        _buildLockedPreselectedDoctorCard(),
                      ] else ...[
                      // Auto-populated Selected Doctor or Clinic Summary Card
                      if (_selectedDoctor != null || _selectedClinic != null) ...[
                        _buildSelectedTargetSummaryCard(),
                        const SizedBox(height: 12),
                      ],

                      if (!_isLockedToPreselectedClinic) ...[
                        InkWell(
                          key: const Key('referral_no_specific_doctor_option'),
                          onTap: () {
                          setState(() {
                            _selectedDoctor = null;
                            _selectedClinic = null;
                            _selectedTimeSlot = null;
                            _slotConflictWarning = null;
                            _resetSelectedClinicDoctorsState();
                            if (_selectedSpecialty == 'All') {
                              _selectedSpecialty = 'General Physician / MBBS';
                            }
                            _specialtyAutoSetByDoctor = false;
                            _errorMessage = null;
                          });
                        },
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: (_selectedDoctor == null && _selectedClinic == null)
                                ? AppTheme.gsNavy.withValues(alpha: 0.05)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: (_selectedDoctor == null && _selectedClinic == null)
                                  ? AppTheme.gsNavy
                                  : const Color(0xFFE2E8F0),
                              width: (_selectedDoctor == null && _selectedClinic == null) ? 1.6 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.auto_awesome_rounded, size: 18, color: AppTheme.gsNavy),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'No specific doctor or clinic — match by specialty',
                                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Icon(
                                (_selectedDoctor == null && _selectedClinic == null)
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_off,
                                color: (_selectedDoctor == null && _selectedClinic == null)
                                    ? AppTheme.gsNavy
                                    : const Color(0xFF94A3B8),
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      ],
                      TextFormField(
                        key: const ValueKey('referral_doctor_search_input'),
                        controller: _searchController,
                        focusNode: _searchFocus,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF0F172A),
                        ),
                        decoration: _inputDecoration(
                          hintText: (_isLockedToPreselectedClinic && _selectedClinic != null)
                              ? 'Search doctors at ${_selectedClinic!.clinicName} by name or speciality'
                              : searchPlaceholderText,
                          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF94A3B8), size: 20),
                          suffixIcon: _searchController.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, color: Color(0xFF94A3B8), size: 18),
                                  onPressed: () => _searchController.clear(),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        (_isLockedToPreselectedClinic && _selectedClinic != null)
                            ? 'Showing eligible doctors associated with ${_selectedClinic!.clinicName}.'
                            : 'Search by doctor name, speciality, clinic name, pincode, or address to select a doctor or clinic.',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF64748B),
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Loading State
                      if (_isSearchingBackend) ...[
                        Container(
                          key: const Key('referral_search_loading'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsNavy),
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(PatientLocaleService().t('searching_doctors_clinics'),
                                  style: const TextStyle(fontSize: 13, color: Color(0xFF475569), fontWeight: FontWeight.w600),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Error State
                      if (_searchErrorMessage != null) ...[
                        Container(
                          key: const Key('referral_search_error'),
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: const Color(0x14FE3434),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0x40FE3434)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.wifi_off_rounded, color: AppTheme.gsRed, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _searchErrorMessage!,
                                  style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 12.5),
                                ),
                              ),
                              TextButton(
                                key: const Key('referral_search_retry_btn'),
                                onPressed: () => _performBackendSearch(_searchController.text.trim()),
                                child: Text(PatientLocaleService().t('retry'), style: const TextStyle(fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Unified Doctor + Clinic Results
                      if (_selectedClinic != null) ...[
                        Container(
                          key: const Key('referral_clinic_associated_doctors_section'),
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.gsNavy.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.groups_rounded, size: 16, color: AppTheme.gsNavy),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Doctors at ${_selectedClinic!.clinicName} (${filteredDoctors.length})',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.gsNavy,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              if (_isLoadingClinicDoctors && filteredDoctors.isEmpty)
                                const Padding(
                                  key: Key('referral_clinic_doctors_loading'),
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsNavy),
                                      ),
                                      SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          'Loading doctors for this clinic...',
                                          style: TextStyle(fontSize: 12.5, color: Color(0xFF475569), fontWeight: FontWeight.w600),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else if (_clinicDoctorsError != null && filteredDoctors.isEmpty)
                                Container(
                                  key: const Key('referral_clinic_doctors_error'),
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: const Color(0x14FE3434),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0x40FE3434)),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 18),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _clinicDoctorsError!,
                                          style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
                                        ),
                                      ),
                                      TextButton(
                                        key: const Key('referral_clinic_doctors_retry_btn'),
                                        onPressed: () => _loadDoctorsForSelectedClinic(_selectedClinic!),
                                        child: Text(PatientLocaleService().t('retry'), style: const TextStyle(fontWeight: FontWeight.bold)),
                                      ),
                                    ],
                                  ),
                                )
                              else if (filteredDoctors.isEmpty)
                                const Padding(
                                  key: Key('referral_clinic_no_doctors'),
                                  padding: EdgeInsets.symmetric(vertical: 8),
                                  child: Text(
                                    'No doctors available in this clinic.',
                                    style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                                  ),
                                )
                              else
                                ListView.separated(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: filteredDoctors.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                                  itemBuilder: (_, idx) {
                                    final cDoc = filteredDoctors[idx];
                                    final isSel = _selectedDoctor != null &&
                                        (_selectedDoctor!.id == cDoc.id ||
                                            (_selectedDoctor!.userId.isNotEmpty &&
                                                _selectedDoctor!.userId == cDoc.userId));
                                    return _buildDoctorCard(cDoc, isSel, _isDoctorFavourite(cDoc));
                                  },
                                ),
                            ],
                          ),
                        ),
                        if (!_isLockedToPreselectedClinic && filteredClinics.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          _buildResultGroupHeader(
                            icon: Icons.local_hospital_rounded,
                            title: 'Clinics (${filteredClinics.length})',
                            accentColor: AppTheme.gsNavy,
                          ),
                          const SizedBox(height: 8),
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: filteredClinics.length > 4 && _searchQuery.isEmpty ? 3 : filteredClinics.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final clinic = filteredClinics[index];
                              final isSelected = _canonicalClinicKey(_selectedClinic!) == _canonicalClinicKey(clinic);
                              return _buildClinicCard(clinic, isSelected);
                            },
                          ),
                        ],
                      ] else if (filteredDoctors.isEmpty && filteredClinics.isEmpty && !_isSearchingBackend)
                        Container(
                          key: const Key('referral_search_no_results'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.search_off_rounded, color: Color(0xFF94A3B8), size: 28),
                              const SizedBox(height: 8),
                              Text(PatientLocaleService().t('no_doctors_clinics_found'),
                                style: const TextStyle(color: Color(0xFF64748B), fontSize: 13, fontWeight: FontWeight.w600),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        )
                      else ...[
                        if (filteredDoctors.isNotEmpty) ...[
                          _buildResultGroupHeader(
                            icon: Icons.medical_services_rounded,
                            title: 'Doctors (${filteredDoctors.length})',
                            accentColor: AppTheme.gsRed,
                          ),
                          const SizedBox(height: 8),
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: filteredDoctors.length > 5 && _searchQuery.isEmpty ? 4 : filteredDoctors.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final doc = filteredDoctors[index];
                              final isSelected = SelectionToggleHelper.isSameSelection<DoctorModel>(
                                current: _selectedDoctor,
                                candidate: doc,
                                idOf: (d) => d.id.trim().isNotEmpty ? d.id : d.userId,
                              );
                              final isFav = _isDoctorFavourite(doc);

                              return _buildDoctorCard(doc, isSelected, isFav);
                            },
                          ),
                        ],
                        if (filteredClinics.isNotEmpty) ...[
                          if (filteredDoctors.isNotEmpty) const SizedBox(height: 14),
                          _buildResultGroupHeader(
                            icon: Icons.local_hospital_rounded,
                            title: 'Clinics (${filteredClinics.length})',
                            accentColor: AppTheme.gsNavy,
                          ),
                          const SizedBox(height: 8),
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: filteredClinics.length > 4 && _searchQuery.isEmpty ? 3 : filteredClinics.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final clinic = filteredClinics[index];
                              final isSelected = SelectionToggleHelper.isSameSelection<ClinicModel>(
                                current: _selectedClinic,
                                candidate: clinic,
                                idOf: _canonicalClinicKey,
                              );
                              return _buildClinicCard(clinic, isSelected);
                            },
                          ),
                        ],
                      ],
                      ],

                      // Step 3: Live Doctor Availability & Smart Time Slot Selection
                      if (_selectedDoctor != null) ...[
                        const SizedBox(height: 20),
                        KeyedSubtree(
                          key: _slotSectionKey,
                          child: _buildSectionLabel('STEP 3 • DOCTOR AVAILABILITY & PREFERRED TIME SLOT'),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: ReferralSlotSelectorPanel(
                            key: _slotPanelKey,
                            doctor: _selectedDoctor!,
                            clinicNameOverride: _selectedClinic?.clinicName,
                            selectedDate: _selectedSlotDate,
                            selectedTimeSlot: _selectedTimeSlot,
                            consultationMode: _selectedConsultationMode,
                            slotConflictWarning: _slotConflictWarning,
                            onDateChanged: (nextDate) {
                              setState(() {
                                _selectedSlotDate = nextDate;
                                _selectedTimeSlot = null;
                                _slotConflictWarning = null;
                              });
                            },
                            onTimeSlotChanged: (slot) {
                              setState(() {
                                _selectedTimeSlot = slot;
                                if (slot != null) _slotConflictWarning = null;
                              });
                            },
                            onConsultationModeChanged: (mode) {
                              setState(() {
                                _selectedConsultationMode = mode;
                                _selectedTimeSlot = null;
                                _slotConflictWarning = null;
                              });
                            },
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),

                      // 4. Note (Optional)
                      _buildSectionLabel('NOTE (OPTIONAL)'),
                      const SizedBox(height: 8),
                      TextFormField(
                        key: const ValueKey('referral_note_input'),
                        controller: _noteController,
                        focusNode: _noteFocus,
                        minLines: 3,
                        maxLines: 4,
                        maxLength: 250,
                        style: const TextStyle(
                          fontSize: 14.5,
                          color: Color(0xFF0F172A),
                          height: 1.35,
                        ),
                        decoration: _inputDecoration(
                          hintText: 'e.g. Looking for braces consultation',
                        ).copyWith(
                          counterStyle: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 5. Attach Photos, X-rays or Reports (Optional)
                      _buildSectionLabel('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (${_attachments.length}/5)'),
                      const SizedBox(height: 10),

                      // 3 Action Pill Buttons (Gallery, Camera, PDF)
                      Row(
                        children: [
                          Expanded(
                            child: _buildAttachmentPillButton(
                              label: 'Gallery',
                              icon: Icons.image_outlined,
                              onTap: _pickFromGallery,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildAttachmentPillButton(
                              label: 'Camera',
                              icon: Icons.camera_alt_outlined,
                              onTap: _pickFromCamera,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildAttachmentPillButton(
                              label: 'PDF',
                              icon: Icons.picture_as_pdf_outlined,
                              onTap: _pickPdf,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Attachments Preview Chips
                      if (_attachments.isNotEmpty) ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _attachments.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final file = entry.value;
                            return _buildAttachmentPreviewChip(file, idx);
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Inline Review Summary Card (single-page consolidated Review section)
                      KeyedSubtree(
                        key: _reviewSectionKey,
                        child: _buildInlineReviewSection(),
                      ),
                      const SizedBox(height: 14),

                      // Error Banner if present
                      if (_errorMessage != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0x14FE3434),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0x40FE3434)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: const TextStyle(color: Color(0xFFFE3434), fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      const SizedBox(height: 80), // Bottom breathing room for sticky/bottom button
                    ],
                  ),
                ),
              ),
            ),

            // Bottom Sticky "Send referral" Button
            _buildBottomActionBar(),
          ],
        ),
          ),
        ),
      ),
    );
        },
      ),
    );
  }

  // ─────────────────────────────────────────────
  // UI SUB-COMPONENTS
  // ─────────────────────────────────────────────
  Widget _buildFourStepProgressHeader() {
    final step1Done = _nameController.text.trim().isNotEmpty &&
        _mobileController.text.replaceAll(RegExp(r'\D'), '').length == 10;
    final step2Done = _selectedDoctor != null || _selectedClinic != null;
    final step3Done = _selectedDoctor != null &&
        _selectedTimeSlot != null &&
        _selectedTimeSlot!.trim().isNotEmpty;
    final activeStep = !step1Done
        ? 1
        : (!step2Done ? 2 : (!step3Done && _selectedDoctor != null ? 3 : 4));

    Widget pill(int step, String title, bool done, bool active, VoidCallback? onTap) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: active
                  ? AppTheme.gsNavy
                  : (done ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC)),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: active
                    ? AppTheme.gsNavy
                    : (done ? const Color(0xFF10B981) : const Color(0xFFE2E8F0)),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  done && !active ? '✓ $step' : '$step',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: active
                        ? Colors.white
                        : (done ? const Color(0xFF047857) : const Color(0xFF64748B)),
                  ),
                ),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: active
                        ? Colors.white
                        : (done ? const Color(0xFF047857) : const Color(0xFF475569)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('referral_four_step_progress_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
      ),
      child: Row(
        children: [
          pill(1, 'Patient', step1Done, activeStep == 1, () => _scrollToSection(_patientSectionKey)),
          const SizedBox(width: 5),
          pill(2, 'Clinic/Dr', step2Done, activeStep == 2, () => _scrollToSection(_doctorSectionKey)),
          const SizedBox(width: 5),
          pill(3, 'Date/Time', step3Done, activeStep == 3, _selectedDoctor != null ? () => _scrollToSection(_slotSectionKey) : null),
          const SizedBox(width: 5),
          pill(4, 'Review', false, activeStep == 4, () => _scrollToSection(_reviewSectionKey)),
        ],
      ),
    );
  }

  Widget _buildInlineReviewSection() {
    final referrerName = _patientService.currentPatient.name.trim().isNotEmpty
        ? _patientService.currentPatient.name.trim()
        : (SessionService().currentSession?.name?.trim().isNotEmpty == true
            ? SessionService().currentSession!.name!.trim()
            : 'Patient');
    final friendName = _nameController.text.trim();
    final friendMobile = _mobileController.text.replaceAll(RegExp(r'\D'), '');
    final specialty = _selectedSpecialty == 'All'
        ? 'All Specialties'
        : _selectedSpecialty;
    final targetLabel = _selectedDoctor != null
        ? _selectedDoctor!.displayFullName
        : (_selectedClinic != null
            ? _selectedClinic!.clinicName
            : 'Match by specialty');
    final dateLabel = (_selectedDoctor != null && _selectedTimeSlot != null && _selectedTimeSlot!.trim().isNotEmpty)
        ? '${_selectedSlotDate.day}/${_selectedSlotDate.month}/${_selectedSlotDate.year} • ${_selectedTimeSlot!.trim()}'
        : '';
    final note = _noteController.text.trim();

    return Container(
      key: const Key('referral_inline_review_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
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
              const Icon(Icons.fact_check_outlined, size: 17, color: AppTheme.gsNavy),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'REVIEW REFERRAL SUMMARY',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: AppTheme.gsNavy,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                key: const Key('referral_review_edit_button'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _scrollToSection(_patientSectionKey),
                child: const Text(
                  'Edit',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 16, color: Color(0xFFE2E8F0)),
          _buildReviewSummaryRow('Referring Patient', referrerName),
          _buildReviewSummaryRow(
            'Friend / Patient',
            friendName.isNotEmpty ? friendName : 'Not entered yet',
          ),
          _buildReviewSummaryRow(
            'Mobile Number',
            friendMobile.isNotEmpty ? '+91 $friendMobile' : 'Not entered yet',
          ),
          _buildReviewSummaryRow('Specialty', specialty),
          _buildReviewSummaryRow('Refer To', targetLabel),
          if (dateLabel.isNotEmpty)
            _buildReviewSummaryRow('Date & Time', dateLabel),
          if (note.isNotEmpty)
            _buildReviewSummaryRow('Note', note),
          if (_attachments.isNotEmpty)
            _buildReviewSummaryRow(
              'Attachments',
              '${_attachments.length} file${_attachments.length == 1 ? '' : 's'} (${_attachments.map((f) => f.name).join(', ')})',
            ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final l10n = PatientLocaleService();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: Color(0xFFF1F5F9), width: 1),
        ),
      ),
      child: Row(
        children: [
          InkWell(
            onTap: () => Navigator.of(context).pop(),
            borderRadius: BorderRadius.circular(20),
            child: Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: Color(0xFFF1F5F9),
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 16,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              l10n.t('refer_a_friend'),
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0F172A),
                letterSpacing: -0.3,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(String label) {
    return Text(
      label,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: Color(0xFF64748B),
        letterSpacing: 0.5,
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hintText,
    Widget? prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(
        fontSize: 14.5,
        color: Color(0xFF94A3B8),
        fontWeight: FontWeight.w400,
      ),
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0), width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppTheme.gsRed, width: 1.2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppTheme.gsRed, width: 1.6),
      ),
    );
  }

  Widget _buildResultGroupHeader({
    required IconData icon,
    required String title,
    required Color accentColor,
  }) {
    return Row(
      children: [
        Icon(icon, size: 15, color: accentColor),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: accentColor,
              letterSpacing: 0.3,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildSelectedTargetSummaryCard() {
    final isDoctor = _selectedDoctor != null;
    final doc = _selectedDoctor;
    final clinic = _selectedClinic;
    final badgeLabel = isDoctor ? 'SELECTED DOCTOR' : 'SELECTED CLINIC';
    final title = isDoctor ? doc!.name : clinic!.clinicName;
    final subtitle = isDoctor
        ? '${doc!.specialty}${doc.clinicName.isNotEmpty ? ' · ${doc.clinicName}' : ''}'
        : [
            if (clinic!.displayAddress.isNotEmpty) clinic.displayAddress,
            if (clinic.pincode.trim().isNotEmpty) 'PIN ${clinic.pincode.trim()}',
          ].join(' · ');
    final locationLine = isDoctor
        ? [
            if (doc!.clinicAddress.trim().isNotEmpty) doc.clinicAddress.trim(),
            if (doc.city.trim().isNotEmpty) doc.city.trim(),
            if (doc.pincode.trim().isNotEmpty) doc.pincode.trim(),
          ].join(', ')
        : _associatedDoctorLabelsForClinic(clinic!).take(2).join(', ');

    return Container(
      key: const Key('referral_selected_summary_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.gsNavy.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.gsNavy, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: isDoctor ? AppTheme.gsRed : AppTheme.gsNavy,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              isDoctor ? Icons.medical_services_rounded : Icons.local_hospital_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  badgeLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: isDoctor ? AppTheme.gsRed : AppTheme.gsNavy,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (locationLine.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    isDoctor ? locationLine : 'Doctors: $locationLine',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          if (_isLockedToPreselectedClinic && _selectedClinic != null)
            TextButton(
              key: const Key('patient_refer_change_clinic_btn'),
              onPressed: () {
                setState(() {
                  _isLockedToPreselectedClinic = false;
                  _selectedDoctor = null;
                  _selectedClinic = null;
                  _selectedTimeSlot = null;
                  _slotConflictWarning = null;
                  if (_specialtyAutoSetByDoctor) {
                    _selectedSpecialty = 'All';
                    _specialtyAutoSetByDoctor = false;
                  }
                  _resetSelectedClinicDoctorsState();
                });
              },
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.gsNavy,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: const Text(
                'Change Clinic',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            )
          else
            IconButton(
              key: const Key('referral_clear_selected_target_btn'),
              tooltip: PatientLocaleService().t('clear_selection'),
              onPressed: () {
                setState(() {
                  _selectedDoctor = null;
                  _selectedClinic = null;
                  _selectedTimeSlot = null;
                  _slotConflictWarning = null;
                  if (_specialtyAutoSetByDoctor) {
                    _selectedSpecialty = 'All';
                    _specialtyAutoSetByDoctor = false;
                  }
                  _resetSelectedClinicDoctorsState();
                });
              },
              icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            ),
        ],
      ),
    );
  }

  Widget _buildLockedPreselectedDoctorCard() {
    final doc = _selectedDoctor;
    if (doc == null) {
      return Container(
        key: const Key('patient_refer_unavailable_doctor_banner'),
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFFECACA)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Selected Doctor Unavailable',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('patient_refer_change_doctor_btn'),
                  onPressed: () {
                    setState(() {
                      _isLockedToPreselectedDoctor = false;
                      _selectedDoctor = null;
                      _selectedClinic = null;
                      _selectedTimeSlot = null;
                      _errorMessage = null;
                    });
                  },
                  child: const Text(
                    'Change Doctor',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Selected doctor is currently unavailable for referrals. Tap Change Doctor to select another doctor.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF991B1B)),
            ),
          ],
        ),
      );
    }

    final resolvedClinics = doc.resolveAssociatedClinicContacts(_patientService.allClinics);
    final seenClinicNames = <String>{};
    final clinicLabels = <String>[];
    for (final c in resolvedClinics) {
      final n = (c['clinicName'] ?? '').trim();
      if (n.isNotEmpty && seenClinicNames.add(n.toLowerCase())) {
        clinicLabels.add(n);
      }
    }
    final locationParts = <String>[
      if (doc.clinicAddress.trim().isNotEmpty) doc.clinicAddress.trim(),
      if (doc.city.trim().isNotEmpty) doc.city.trim(),
      if (doc.pincode.trim().isNotEmpty) doc.pincode.trim(),
    ];
    final locationLine = locationParts.join(', ');

    return Container(
      key: const Key('patient_refer_selected_doctor_only_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.gsNavy.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.gsNavy, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_rounded, size: 17, color: AppTheme.gsNavy),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'SELECTED DOCTOR',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: AppTheme.gsNavy,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                key: const Key('patient_refer_change_doctor_btn'),
                onPressed: () {
                  setState(() {
                    _isLockedToPreselectedDoctor = false;
                    _selectedDoctor = null;
                    _selectedClinic = null;
                    _selectedTimeSlot = null;
                    _slotConflictWarning = null;
                    _errorMessage = null;
                  });
                },
                icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                label: const Text(
                  'Change Doctor',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.gsNavy,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            doc.name,
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            [
              if (doc.specialty.trim().isNotEmpty) doc.specialty.trim(),
              if (doc.qualification.trim().isNotEmpty) doc.qualification.trim(),
            ].join(' · '),
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF475569),
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          if (clinicLabels.isNotEmpty)
            ...clinicLabels.map(
              (cName) => Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(Icons.local_hospital_outlined, size: 13.5, color: Color(0xFF475569)),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        'Clinic: $cName',
                        style: const TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            const Text(
              'Clinic information not available',
              style: TextStyle(
                fontSize: 12,
                fontStyle: FontStyle.italic,
                color: Color(0xFF64748B),
              ),
            ),
          if (locationLine.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              locationLine,
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildClinicCard(ClinicModel clinic, bool isSelected) {
    final addressParts = <String>[
      if (clinic.displayAddress.isNotEmpty) clinic.displayAddress,
      if (clinic.city.trim().isNotEmpty &&
          !clinic.displayAddress.toLowerCase().contains(clinic.city.trim().toLowerCase()))
        clinic.city.trim(),
      if (clinic.pincode.trim().isNotEmpty) 'PIN ${clinic.pincode.trim()}',
    ];
    final associatedDoctors = _associatedDoctorLabelsForClinic(clinic);

    return InkWell(
      key: Key('referral_clinic_result_${clinic.id}'),
      onTap: () => _selectClinic(clinic),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.gsNavy.withValues(alpha: 0.04) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
            width: isSelected ? 1.8 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppTheme.gsNavy,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Center(
                child: Icon(Icons.local_hospital_rounded, color: Colors.white, size: 22),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.gsNavy.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(PatientLocaleService().t('clinic_label'),
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.gsNavy,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          clinic.clinicName,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0F172A),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (addressParts.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.location_on_outlined, size: 13.5, color: Color(0xFF64748B)),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            addressParts.join(' · '),
                            style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (associatedDoctors.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        ...associatedDoctors.take(2).map((docLabel) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                docLabel,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF334155),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            )),
                        if (associatedDoctors.length > 2)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                            decoration: BoxDecoration(
                              color: AppTheme.gsNavy.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '+${associatedDoctors.length - 2} doctors',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 22,
              height: 22,
              margin: const EdgeInsets.only(top: 4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? AppTheme.gsNavy : const Color(0xFFCBD5E1),
                  width: 2,
                ),
              ),
              child: isSelected
                  ? Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDoctorCard(DoctorModel doc, bool isSelected, bool isFav) {
    final locationParts = <String>[
      if (doc.clinicAddress.trim().isNotEmpty) doc.clinicAddress.trim(),
      if (doc.city.trim().isNotEmpty &&
          !doc.clinicAddress.toLowerCase().contains(doc.city.trim().toLowerCase()))
        doc.city.trim(),
      if (doc.pincode.trim().isNotEmpty) 'PIN ${doc.pincode.trim()}',
    ];

    return InkWell(
      key: Key('referral_doctor_result_${doc.id}'),
      onTap: () {
        setState(() {
          final nextDoc = SelectionToggleHelper.toggleSingle<DoctorModel>(
            current: _selectedDoctor,
            tapped: doc,
            idOf: (d) => d.id.trim().isNotEmpty ? d.id : d.userId,
          );
          _selectedDoctor = nextDoc;
          if (nextDoc == null) {
            _selectedTimeSlot = null;
            _slotConflictWarning = null;
            if (_specialtyAutoSetByDoctor) {
              _selectedSpecialty = 'All';
              _specialtyAutoSetByDoctor = false;
            }
            return;
          }
          // Auto-keep or resolve the doctor's associated clinic so Clinic + Doctor stay paired cleanly
          if (_selectedClinic == null && (nextDoc.clinicId.trim().isNotEmpty || nextDoc.clinicName.trim().isNotEmpty)) {
            final matchingClinic = _patientService.allClinics.cast<ClinicModel?>().firstWhere(
              (c) =>
                  c != null &&
                  ((nextDoc.clinicId.trim().isNotEmpty && c.id.trim() == nextDoc.clinicId.trim()) ||
                      (nextDoc.clinicName.trim().isNotEmpty &&
                          c.clinicName.trim().toLowerCase() == nextDoc.clinicName.trim().toLowerCase())),
              orElse: () => null,
            );
            _selectedClinic = matchingClinic;
          }
          _selectedTimeSlot = null;
          _slotConflictWarning = null;
          _selectedConsultationMode = nextDoc.supportsInPersonConsultation ? 'In-Person' : 'Online';
          if (nextDoc.specialty.trim().isNotEmpty && _selectedSpecialty == 'All') {
            _selectedSpecialty = nextDoc.specialty.trim();
            _specialtyAutoSetByDoctor = true;
          }
          _errorMessage = null;
        });
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.gsNavy.withValues(alpha: 0.03) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
            width: isSelected ? 1.8 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            // Red Rounded Doctor Avatar (Matching Screenshot)
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppTheme.gsRed,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: doc.photoBytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(
                          doc.photoBytes!,
                          width: 44,
                          height: 44,
                          fit: BoxFit.cover,
                        ),
                      )
                    : Text(
                        doc.name.isNotEmpty
                            ? (doc.name.startsWith('Dr.') && doc.name.length > 3
                                ? doc.name.substring(3).trim()[0].toUpperCase()
                                : doc.name[0].toUpperCase())
                            : 'D',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),

            // Doctor Info (Badge, Name, Specialty, Clinic, Location)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.gsRed.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(PatientLocaleService().t('doctor_label'),
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.gsRed,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          doc.name,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0F172A),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (isFav) ...[
                        const Icon(
                          Icons.favorite_rounded,
                          color: AppTheme.gsRed,
                          size: 13,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          '${doc.specialty}${doc.clinicName.isNotEmpty ? ' · ${doc.clinicName}' : ''}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF475569),
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (locationParts.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      locationParts.join(' · '),
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),

            // Radio Control
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? AppTheme.gsNavy : const Color(0xFFCBD5E1),
                  width: 2,
                ),
              ),
              child: isSelected
                  ? Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttachmentPillButton({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: const Color(0xFF475569)),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1E293B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttachmentPreviewChip(PickedRecordFile file, int index) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            file.isPdf ? Icons.picture_as_pdf_rounded : Icons.image_rounded,
            size: 16,
            color: file.isPdf ? AppTheme.gsRed : AppTheme.gsNavy,
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: Text(
              file.name,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Color(0xFF1E293B)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '(${file.formattedSize})',
            style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: () => _removeAttachment(index),
            child: const Icon(Icons.close_rounded, size: 16, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomActionBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(
          top: BorderSide(color: Color(0xFFF1F5F9), width: 1),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SizedBox(
        width: double.infinity,
        height: 52,
        child: ElevatedButton.icon(
          key: const ValueKey('referral_send_button'),
          onPressed: _isSubmitting ? null : _handleSendReferral,
          icon: _isSubmitting
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.2),
                )
              : const Icon(Icons.send_rounded, size: 18),
          label: Text(
            _isSubmitting ? PatientLocaleService().t('saving') : PatientLocaleService().t('send_referral'),
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.2,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.gsNavy,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ),
    );
  }
}
