import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/booking_rules_config.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/models/doctor_availability.dart';
import '../../../../core/models/specialty_clinical_config.dart';
import '../../../../core/utils/selection_toggle_helper.dart';
import '../../../../core/utils/doctor_search_helper.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';

class BookVisitFlowDialog extends StatefulWidget {
  final DoctorModel? preselectedDoctor;
  final ClinicModel? preselectedClinic;
  final String? initialSpecialtyFilter;
  final String initialConsultationMode;
  final DateTime? initialDate;
  final String? initialTimeSlot;
  final Duration autoRefreshInterval;
  final bool enableAutoRefresh;
  final VoidCallback? onBookingSuccess;

  const BookVisitFlowDialog({
    super.key,
    this.preselectedDoctor,
    this.preselectedClinic,
    this.initialSpecialtyFilter,
    this.initialConsultationMode = 'In-Person',
    this.initialDate,
    this.initialTimeSlot,
    this.autoRefreshInterval = const Duration(seconds: 15),
    this.enableAutoRefresh = true,
    this.onBookingSuccess,
  });

  static Future<void> show(
    BuildContext context, {
    DoctorModel? preselectedDoctor,
    ClinicModel? preselectedClinic,
    String? initialSpecialtyFilter,
    String initialConsultationMode = 'In-Person',
    DateTime? initialDate,
    String? initialTimeSlot,
    Duration autoRefreshInterval = const Duration(seconds: 15),
    bool enableAutoRefresh = true,
    VoidCallback? onBookingSuccess,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => BookVisitFlowDialog(
        preselectedDoctor: preselectedDoctor,
        preselectedClinic: preselectedClinic,
        initialSpecialtyFilter: initialSpecialtyFilter,
        initialConsultationMode: initialConsultationMode,
        initialDate: initialDate,
        initialTimeSlot: initialTimeSlot,
        autoRefreshInterval: autoRefreshInterval,
        enableAutoRefresh: enableAutoRefresh,
        onBookingSuccess: onBookingSuccess,
      ),
    );
  }

  @override
  State<BookVisitFlowDialog> createState() => _BookVisitFlowDialogState();
}

class _BookVisitFlowDialogState extends State<BookVisitFlowDialog> {
  final PatientProblemService _patientService = PatientProblemService();

  // Step state: 1: Select Doctor, 2: Date & Slot, 3: Reason, 4: Review, 5: Success
  int _currentStep = 1;

  // Step 1: Doctor Selection & 6-Field Search (Name, Specialty, Clinic, Clinic Mobile, Doctor Mobile, Pincode)
  DoctorModel? _selectedDoctor;
  String? _selectedClinicId;
  String? _selectedClinicName;
  final TextEditingController _doctorSearchController = TextEditingController();
  String _doctorSearchQuery = '';
  String _selectedSpecialtyFilter = 'All';
  List<DoctorModel>? _backendFilteredDoctors;
  List<ClinicModel>? _backendFilteredClinics;
  Timer? _doctorSearchDebounce;
  int _doctorSearchSeq = 0;
  bool _isSearchingDoctors = false;
  bool _strictConsultationModeFilter = false;

  // Step 2: Mode, Date & Slot
  late String _selectedConsultationMode; // 'In-Person' or 'Online'
  DateTime _selectedDate = DateTime.now().add(const Duration(days: 1));
  String? _selectedTimeSlot;
  DoctorAvailabilityModel? _doctorAvailability;
  final Map<String, DoctorAvailabilityModel> _configuredDateMap = {};
  bool _isLoadingSlots = false;

  // Step 3: Reason & Symptoms (dynamic per selected doctor's specialty)
  String _selectedCategory = 'Routine Medical Checkup';
  final TextEditingController _symptomsController = TextEditingController();
  String _selectedSeverity = 'Mild';

  // Step 4 & 5: Submission, Temporary Slot Lock & Earlier-Slot Preference Status
  bool _isSubmitting = false;
  bool _isAcquiringLock = false;
  String? _errorMessage;
  String? _slotRefreshNotice;
  bool _appliedInitialSlot = false;
  String? _selectedReleasedSlotId;
  SlotLockModel? _activeSlotLock;
  int _lockSecondsRemaining = 0;
  Timer? _lockCountdownTimer;
  bool _notifyEarlierSlots = false;
  bool _isSavingNotifPref = false;
  RealtimeChannel? _availabilityRealtimeChannel;
  Timer? _availabilityRefreshTimer;

  List<String> get _specialtyFilters => [
        'All',
        ...SpecialtyClinicalConfig.allSelectableSpecialties(
          activeSpecialties: _patientService.activeSpecialties,
          registeredDoctorSpecialties: _patientService.allDoctors.map((d) => d.specialty),
        ),
      ];

  SpecialtyClinicalProfile get _activeClinicalProfile {
    final targetSpec = _selectedDoctor?.specialty.trim().isNotEmpty == true
        ? _selectedDoctor!.specialty
        : (_selectedSpecialtyFilter != 'All' ? _selectedSpecialtyFilter : 'General Medicine');
    return SpecialtyClinicalConfig.forSpecialty(targetSpec);
  }

  List<String> get _categories {
    final list = List<String>.from(_activeClinicalProfile.triageCategories);
    if (!list.contains('Routine Medical Checkup')) {
      list.add('Routine Medical Checkup');
    }
    if (!list.contains('Other Medical Concern')) {
      list.add('Other Medical Concern');
    }
    return list;
  }

  @override
  void initState() {
    super.initState();
    final rawInitMode = widget.initialConsultationMode.trim().toLowerCase();
    _strictConsultationModeFilter = rawInitMode.contains('online');
    _selectedConsultationMode = rawInitMode.contains('online')
        ? 'Online'
        : 'In-Person';
    if (widget.preselectedClinic != null) {
      _selectedClinicId = widget.preselectedClinic!.id.trim();
      _selectedClinicName = widget.preselectedClinic!.clinicName.trim();
    }
    if (widget.initialDate != null) {
      _selectedDate = DateTime(widget.initialDate!.year, widget.initialDate!.month, widget.initialDate!.day);
    }
    if (widget.initialSpecialtyFilter != null && widget.initialSpecialtyFilter!.trim().isNotEmpty) {
      _selectedSpecialtyFilter = widget.initialSpecialtyFilter!.trim();
    }
    if (widget.preselectedDoctor != null && widget.preselectedDoctor!.isAvailable) {
      _selectedDoctor = widget.preselectedDoctor;
      _syncSelectedClinicForDoctor(widget.preselectedDoctor!);
      _syncConsultationModeForDoctor(widget.preselectedDoctor!);
      _selectedCategory = _categories.first;
      _currentStep = 2; // Jump directly to Date & Slot if doctor preselected
      _loadDoctorAvailability();
    } else if (widget.preselectedDoctor != null && !widget.preselectedDoctor!.isAvailable) {
      _errorMessage = 'Doctor is currently unavailable and not accepting new bookings.';
      _currentStep = 1;
    }
    _patientService.addListener(_onPatientServiceUpdated);
    // Subscribe to Supabase Realtime updates with safe periodic refresh fallback
    _setupLiveAvailabilitySync();
    // Refresh live doctors and clinics in background so clinic phones & pincodes resolve accurately
    _patientService.syncDoctorsFromApi();
    _patientService.syncClinicsFromApi();
  }

  void _onPatientServiceUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  List<Map<String, String>> _resolveDoctorClinics(DoctorModel doc) {
    final contacts = doc.resolveAssociatedClinicContacts(_patientService.allClinics);
    if (contacts.isNotEmpty) return contacts;
    if (doc.clinicName.trim().isNotEmpty) {
      return [
        {
          'clinicId': doc.clinicId.trim(),
          'clinicName': doc.clinicName.trim(),
          'phone': doc.phone.trim(),
          'city': doc.city.trim(),
          'clinicAddress': doc.clinicAddress.trim(),
        },
      ];
    }
    return const [];
  }

  void _syncSelectedClinicForDoctor(DoctorModel doc) {
    if (widget.preselectedClinic != null) {
      _selectedClinicId = widget.preselectedClinic!.id.trim();
      _selectedClinicName = widget.preselectedClinic!.clinicName.trim();
      return;
    }
    final clinics = _resolveDoctorClinics(doc);
    if (clinics.isNotEmpty) {
      final existingMatch = (_selectedClinicId != null && _selectedClinicId!.isNotEmpty)
          ? clinics.where((c) => (c['clinicId'] ?? '').trim() == _selectedClinicId).firstOrNull
          : null;
      final chosen = existingMatch ?? clinics.first;
      _selectedClinicId = (chosen['clinicId'] ?? doc.clinicId).trim();
      _selectedClinicName = (chosen['clinicName'] ?? doc.clinicName).trim();
    } else {
      _selectedClinicId = doc.clinicId.trim();
      _selectedClinicName = doc.clinicName.trim();
    }
  }

  String get _effectiveSelectedClinicId {
    if (widget.preselectedClinic != null && widget.preselectedClinic!.id.trim().isNotEmpty) {
      return widget.preselectedClinic!.id.trim();
    }
    if (_selectedClinicId != null && _selectedClinicId!.trim().isNotEmpty) {
      return _selectedClinicId!.trim();
    }
    return _selectedDoctor?.clinicId.trim() ?? '';
  }

  String get _effectiveSelectedClinicName {
    if (widget.preselectedClinic != null && widget.preselectedClinic!.clinicName.trim().isNotEmpty) {
      return widget.preselectedClinic!.clinicName.trim();
    }
    if (_selectedClinicName != null && _selectedClinicName!.trim().isNotEmpty) {
      return _selectedClinicName!.trim();
    }
    final doc = _selectedDoctor;
    if (doc == null) return '';
    final clinics = _resolveDoctorClinics(doc);
    if (clinics.isNotEmpty && (clinics.first['clinicName'] ?? '').trim().isNotEmpty) {
      return clinics.first['clinicName']!.trim();
    }
    return doc.clinicName.trim();
  }

  void _onDoctorSearchChanged(String raw) {
    final trimmed = raw.trim();
    _doctorSearchDebounce?.cancel();
    final int seq = ++_doctorSearchSeq;
    if (trimmed.isEmpty) {
      setState(() {
        _doctorSearchQuery = '';
        _backendFilteredDoctors = null;
        _backendFilteredClinics = null;
        _isSearchingDoctors = false;
      });
      return;
    }

    setState(() {
      _doctorSearchQuery = trimmed;
      _isSearchingDoctors = true;
    });

    _doctorSearchDebounce = Timer(const Duration(milliseconds: 220), () {
      if (mounted && seq == _doctorSearchSeq) {
        _runBackendBookingDoctorSearch(trimmed, seq);
      }
    });
  }

  void _clearDoctorSearch() {
    _doctorSearchDebounce?.cancel();
    _doctorSearchSeq++;
    _doctorSearchController.clear();
    setState(() {
      _doctorSearchQuery = '';
      _backendFilteredDoctors = null;
      _backendFilteredClinics = null;
      _isSearchingDoctors = false;
    });
  }

  Future<void> _runBackendBookingDoctorSearch(String query, int expectedSeq) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return;
    final bool isPincodeQuery = RegExp(r'^\d{3,6}$').hasMatch(cleanQuery);
    try {
      final results = await Future.wait<Map<String, dynamic>>([
        _patientService.fetchDoctorsFilteredWithResult(
          search: cleanQuery,
          includeUnavailable: false,
        ),
        ApiService().fetchClinicsFilteredWithResult(
          search: cleanQuery,
          pincode: isPincodeQuery ? cleanQuery : null,
        ),
      ]);
      if (!mounted || expectedSeq != _doctorSearchSeq) return;
      final docRes = results[0];
      final clinicRes = results[1];
      final remoteDocs = docRes['success'] == true
          ? List<DoctorModel>.from((docRes['doctors'] as List?) ?? const <DoctorModel>[])
          : null;
      final rawClinics = (clinicRes['clinics'] as List?) ?? const <dynamic>[];
      final remoteClinics = clinicRes['success'] == true
          ? rawClinics
              .whereType<Map>()
              .map((m) => ClinicModel.fromJson(Map<String, dynamic>.from(m)))
              .toList()
          : null;
      setState(() {
        _backendFilteredDoctors = remoteDocs;
        _backendFilteredClinics = remoteClinics;
        _isSearchingDoctors = false;
      });
    } catch (_) {
      if (!mounted || expectedSeq != _doctorSearchSeq) return;
      setState(() {
        _isSearchingDoctors = false;
      });
    }
  }

  static String _doctorAvatarInitial(String rawName) {
    final stripped = rawName
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceFirst(RegExp(r'^(?:dr\.\s*|dr\s+)+', caseSensitive: false), '')
        .trim();
    if (stripped.isNotEmpty) {
      return stripped[0].toUpperCase();
    }
    final fallback = rawName.trim();
    return fallback.isNotEmpty ? fallback[0].toUpperCase() : 'D';
  }

  Widget _buildDoctorAvatar(DoctorModel doc, {double radius = 22, double fontSize = 16}) {
    final size = radius * 2;
    final initialWidget = Center(
      child: Text(
        _doctorAvatarInitial(doc.displayFullName),
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: AppTheme.primaryBlue,
          fontSize: fontSize,
        ),
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.primaryBlue.withValues(alpha: 0.12),
      ),
      child: doc.photoBytes != null && doc.photoBytes!.isNotEmpty
          ? ClipOval(
              child: Image.memory(
                doc.photoBytes!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => initialWidget,
              ),
            )
          : (doc.profileImageUrl != null && doc.profileImageUrl!.trim().isNotEmpty)
              ? ClipOval(
                  child: GsCachedNetworkImage(
                    imageUrl: doc.profileImageUrl!.trim(),
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    placeholder: initialWidget,
                    errorWidget: initialWidget,
                  ),
                )
              : initialWidget,
    );
  }

  void _syncConsultationModeForDoctor(DoctorModel doc) {
    final supportsInPerson = doc.inPersonConsultationEnabled;
    final supportsOnline = doc.onlineConsultationEnabled;
    if (_selectedConsultationMode == 'In-Person' && !supportsInPerson && supportsOnline) {
      _selectedConsultationMode = 'Online';
    } else if (_selectedConsultationMode == 'Online' && !supportsOnline && supportsInPerson) {
      _selectedConsultationMode = 'In-Person';
    }
  }

  void _setupLiveAvailabilitySync() {
    unawaited(SessionService().bindRealtimeSession());
    try {
      final channelName = 'booking_avail_${DateTime.now().microsecondsSinceEpoch}';
      _availabilityRealtimeChannel = Supabase.instance.client
          .channel(channelName)
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'appointments',
            callback: (_) {
              if (mounted && _selectedDoctor != null && !_isSubmitting) {
                unawaited(_loadDoctorAvailability(silent: true));
              }
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'doctor_availability',
            callback: (_) {
              if (mounted && _selectedDoctor != null && !_isSubmitting) {
                unawaited(_loadDoctorAvailability(silent: true));
              }
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'released_slots',
            callback: (_) {
              if (mounted && _selectedDoctor != null && !_isSubmitting) {
                unawaited(_loadDoctorAvailability(silent: true));
              }
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'doctor_scheduling_settings',
            callback: (_) {
              if (mounted && _selectedDoctor != null && !_isSubmitting) {
                unawaited(_loadDoctorAvailability(silent: true));
              }
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'appointment_slot_locks',
            callback: (_) {
              if (mounted && _selectedDoctor != null && !_isSubmitting && _currentStep == 2) {
                unawaited(_loadDoctorAvailability(silent: true));
              }
            },
          )
          .subscribe();
    } catch (e) {
      debugPrint('Booking Realtime fallback notice: $e');
    }

    if (widget.enableAutoRefresh && widget.autoRefreshInterval > Duration.zero) {
      _availabilityRefreshTimer?.cancel();
      _availabilityRefreshTimer = Timer.periodic(widget.autoRefreshInterval, (_) {
        if (mounted && _currentStep == 2 && _selectedDoctor != null && !_isSubmitting && !_isLoadingSlots) {
          unawaited(_loadDoctorAvailability(silent: true));
        }
      });
    }
  }

  String _formatDateIsoLocal(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  Future<void> _loadDoctorAvailability({bool silent = false}) async {
    if (_selectedDoctor == null) return;
    final docId = _selectedDoctor!.id.isNotEmpty ? _selectedDoctor!.id : _selectedDoctor!.userId;
    if (docId.isEmpty) return;

    final previousSelectedSlot = _selectedTimeSlot;
    if (!silent) {
      unawaited(_loadDoctorNotificationPreference(docId));
      setState(() {
        _isLoadingSlots = true;
        _selectedTimeSlot = null;
        _selectedReleasedSlotId = null;
        _slotRefreshNotice = null;
      });
    }

    try {
      final avail = await _patientService.getDoctorAvailability(
        docId,
        _selectedDate,
        consultationType: _selectedConsultationMode,
      );
      final blocked = await _patientService.getBlockedDates(docId);
      if (mounted) {
        setState(() {
          _doctorAvailability = avail;
          _configuredDateMap[_formatDateIsoLocal(_selectedDate)] = avail;
          for (final b in blocked) {
            if (b.date.isNotEmpty) {
              _configuredDateMap[b.date] = b;
            }
          }

          // Handle deep-linked initialTimeSlot on first availability load
          if (!_appliedInitialSlot &&
              widget.initialTimeSlot != null &&
              widget.initialTimeSlot!.trim().isNotEmpty) {
            _appliedInitialSlot = true;
            final targetSlot = widget.initialTimeSlot!.trim();
            final matchedSlot = avail.allSlots
                .where((s) => s.trim().toLowerCase() == targetSlot.toLowerCase())
                .firstOrNull;
            if (matchedSlot != null &&
                !avail.isBlocked &&
                !avail.bookedSlots.any((b) => b.trim().toLowerCase() == matchedSlot.trim().toLowerCase()) &&
                !avail.lockedSlots.any((l) => l.trim().toLowerCase() == matchedSlot.trim().toLowerCase()) &&
                !_isSlotBooked(matchedSlot)) {
              _selectedTimeSlot = matchedSlot;
              _selectedReleasedSlotId = _findReleasedSlotIdForTime(matchedSlot);
              _slotRefreshNotice = null;
            } else {
              _selectedTimeSlot = null;
              _selectedReleasedSlotId = null;
              _slotRefreshNotice = 'This slot is no longer available. Please select another time.';
            }
          } else if (silent && previousSelectedSlot != null && previousSelectedSlot.trim().isNotEmpty) {
            final stillInList = avail.allSlots.any(
              (s) => s.trim().toLowerCase() == previousSelectedSlot.trim().toLowerCase(),
            );
            final nowBooked = avail.isBlocked ||
                !stillInList ||
                avail.bookedSlots.any((b) => b.trim().toLowerCase() == previousSelectedSlot.trim().toLowerCase()) ||
                avail.lockedSlots.any((l) => l.trim().toLowerCase() == previousSelectedSlot.trim().toLowerCase()) ||
                _isSlotBooked(previousSelectedSlot);
            if (nowBooked) {
              _selectedTimeSlot = null;
              _selectedReleasedSlotId = null;
              _slotRefreshNotice = 'This slot is no longer available. Please select another time.';
            }
          }

          _isLoadingSlots = false;
        });
      }
    } catch (_) {
      if (mounted && !silent) {
        setState(() {
          _isLoadingSlots = false;
        });
      }
    }
  }

  Future<void> _loadDoctorNotificationPreference(String docId) async {
    try {
      final pref = await _patientService.getPatientDoctorPreference(docId);
      if (mounted && pref != null) {
        setState(() => _notifyEarlierSlots = pref.notifyEarlierSlots);
      }
    } catch (_) {}
  }

  Future<void> _toggleEarlierSlotNotification(bool enabled) async {
    if (_selectedDoctor == null || _isSavingNotifPref) return;
    final docId = _selectedDoctor!.id.isNotEmpty ? _selectedDoctor!.id : _selectedDoctor!.userId;
    if (docId.isEmpty) return;
    final prev = _notifyEarlierSlots;
    setState(() {
      _notifyEarlierSlots = enabled;
      _isSavingNotifPref = true;
    });
    final res = await _patientService.savePatientDoctorPreference(
      dentistId: docId,
      isFavorite: true,
      notifyEarlierSlots: enabled,
      preferredConsultationType: _selectedConsultationMode,
      preferredDate: _formatDateIsoLocal(_selectedDate),
    );
    if (!mounted) return;
    setState(() {
      _isSavingNotifPref = false;
      if (res['success'] != true) {
        _notifyEarlierSlots = prev;
      }
    });
  }

  String? _findReleasedSlotIdForTime(String slotStr) {
    final avail = _doctorAvailability;
    if (avail == null) return null;
    final norm = slotStr.trim().toLowerCase();
    for (final rel in avail.releasedSlots) {
      final t = (rel['startTime'] ?? rel['start_time'] ?? '').toString().trim().toLowerCase();
      if (t == norm) {
        final id = (rel['releasedSlotId'] ?? rel['id'] ?? '').toString().trim();
        if (id.isNotEmpty) return id;
      }
    }
    for (final item in avail.slotItems) {
      final t = (item['startTime'] ?? item['start_time'] ?? '').toString().trim().toLowerCase();
      if (t == norm && item['isReleasedSlot'] == true) {
        final id = (item['releasedSlotId'] ?? item['id'] ?? '').toString().trim();
        if (id.isNotEmpty) return id;
      }
    }
    return null;
  }

  void _startLockCountdown(SlotLockModel lock) {
    _lockCountdownTimer?.cancel();
    _activeSlotLock = lock;
    final secs = lock.remaining.inSeconds.clamp(0, 900);
    _lockSecondsRemaining = secs;
    _lockCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final left = _activeSlotLock?.remaining.inSeconds ?? 0;
      if (left <= 0) {
        timer.cancel();
        final expiredLockId = _activeSlotLock?.lockId;
        if (expiredLockId != null && expiredLockId.isNotEmpty) {
          unawaited(_patientService.releaseSlotLock(expiredLockId));
        }
        setState(() {
          _activeSlotLock = null;
          _lockSecondsRemaining = 0;
          _selectedTimeSlot = null;
          _selectedReleasedSlotId = null;
          if (_currentStep == 3 || _currentStep == 4) {
            _currentStep = 2;
          }
          _slotRefreshNotice = 'Your temporary slot reservation expired. Please select a time slot again.';
          _errorMessage = null;
        });
        unawaited(_loadDoctorAvailability(silent: true));
      } else {
        setState(() => _lockSecondsRemaining = left);
      }
    });
  }

  Future<void> _releaseActiveLock({bool silent = true}) async {
    _lockCountdownTimer?.cancel();
    final lockId = _activeSlotLock?.lockId;
    _activeSlotLock = null;
    _lockSecondsRemaining = 0;
    if (lockId != null && lockId.isNotEmpty) {
      try {
        await _patientService.releaseSlotLock(lockId);
      } catch (_) {}
    }
    if (!silent && mounted) setState(() {});
  }

  String _formatCountdown(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  bool _doctorSupportsConsultationMode(DoctorModel? doc, String mode) {
    if (doc == null) return true;
    final isOnline = mode.trim().toLowerCase() == 'online';
    return isOnline ? doc.onlineConsultationEnabled : doc.inPersonConsultationEnabled;
  }

  String _unsupportedModeErrorMessage(String mode) {
    if (mode.trim().toLowerCase() == 'online') {
      return 'This doctor does not offer Online consultations. Please select In-Person Consultation or choose an online-enabled doctor.';
    }
    return 'This doctor provides Online consultations only and is not available for In-Person clinic visits.';
  }

  Future<void> _acquireLockAndProceedToStep3() async {
    if (_selectedDoctor == null || _selectedTimeSlot == null || _isAcquiringLock) return;
    if (!_doctorSupportsConsultationMode(_selectedDoctor, _selectedConsultationMode)) {
      final msg = _unsupportedModeErrorMessage(_selectedConsultationMode);
      setState(() {
        _slotRefreshNotice = msg;
        _errorMessage = msg;
      });
      return;
    }
    final docId = _selectedDoctor!.id.isNotEmpty ? _selectedDoctor!.id : _selectedDoctor!.userId;
    final releasedId = _selectedReleasedSlotId ?? _findReleasedSlotIdForTime(_selectedTimeSlot!);

    setState(() {
      _isAcquiringLock = true;
      _slotRefreshNotice = null;
      _errorMessage = null;
    });

    final lockRes = await _patientService.acquireSlotLock(
      dentistId: docId,
      date: _selectedDate,
      timeSlot: _selectedTimeSlot!,
      consultationType: _selectedConsultationMode,
      releasedSlotId: releasedId,
    );

    if (!mounted) return;

    if (lockRes['success'] == true && (lockRes['lockId'] ?? '').toString().isNotEmpty) {
      final lockModel = SlotLockModel.fromJson(lockRes, fallbackDentistId: docId);
      setState(() {
        _isAcquiringLock = false;
        _selectedReleasedSlotId = releasedId;
        _currentStep = 3;
      });
      _startLockCountdown(lockModel);
      return;
    }

    final reason = (lockRes['reason'] ?? '').toString().toUpperCase();
    // Explicit conflict / lock / released-slot rejection -> keep on Step 2 and refresh live slots!
    if (releasedId != null ||
        reason == 'SLOT_LOCKED' ||
        reason == 'APPOINTMENT_CONFLICT' ||
        reason == 'RELEASED_SLOT_UNAVAILABLE' ||
        reason == 'RELEASED_SLOT_LOCK_REQUIRED' ||
        reason == 'DAILY_LIMIT_REACHED' ||
        reason == 'DATE_BLOCKED' ||
        reason == 'SLOT_BLOCKED' ||
        reason == 'OVERLAPS_BREAK' ||
        reason == 'OUTSIDE_WORKING_HOURS' ||
        reason == 'NON_WORKING_DAY' ||
        reason == 'CONSULTATION_TYPE_DISABLED') {
      setState(() {
        _isAcquiringLock = false;
        _selectedTimeSlot = null;
        _selectedReleasedSlotId = null;
        _slotRefreshNotice = lockRes['message']?.toString() ??
            'This slot is no longer available. Please select another time.';
      });
      unawaited(_loadDoctorAvailability(silent: true));
      return;
    }

    // Offline/unauthenticated local unit-test fallback for regular slots only
    setState(() {
      _isAcquiringLock = false;
      _currentStep = 3;
    });
  }

  @override
  void dispose() {
    _doctorSearchDebounce?.cancel();
    _doctorSearchController.dispose();
    _patientService.removeListener(_onPatientServiceUpdated);
    _lockCountdownTimer?.cancel();
    if (_activeSlotLock != null && _currentStep < 5) {
      unawaited(_patientService.releaseSlotLock(_activeSlotLock!.lockId));
    }
    _availabilityRefreshTimer?.cancel();
    if (_availabilityRealtimeChannel != null) {
      try {
        Supabase.instance.client.removeChannel(_availabilityRealtimeChannel!);
      } catch (_) {}
    }
    _symptomsController.dispose();
    super.dispose();
  }

  // Helper to check if a specific time slot overlaps an active appointment (unified Online + In-Person calendar + buffer)
  bool _isSlotBooked(String slot) {
    if (_selectedDoctor == null) return false;
    final docId = _selectedDoctor!.id.isNotEmpty ? _selectedDoctor!.id : _selectedDoctor!.userId;
    final dateStr = _formatDateIsoLocal(_selectedDate);
    final candStart = BookingRulesConfig.parseClockSlotMinutes(slot);
    final candDur = BookingRulesConfig.durationForMode(_selectedConsultationMode);
    final candBuf = BookingRulesConfig.bufferForMode(_selectedConsultationMode);
    final candEnd = candStart != null ? candStart + candDur + candBuf : null;

    if (_doctorAvailability != null) {
      if (_doctorAvailability!.bookedSlots.any((b) => b.trim().toLowerCase() == slot.trim().toLowerCase())) {
        return true;
      }
      if (candStart != null && candEnd != null) {
        for (final b in _doctorAvailability!.blockedSlots) {
          final bStart = int.tryParse(b['startMin']?.toString() ?? '') ??
              BookingRulesConfig.parseClockSlotMinutes(b['startTime']?.toString() ?? b['slot']?.toString() ?? '');
          final bEnd = int.tryParse(b['endMin']?.toString() ?? '') ??
              BookingRulesConfig.parseClockSlotMinutes(b['endTime']?.toString() ?? '') ??
              (bStart != null ? bStart + BookingRulesConfig.defaultSlotIntervalMinutes : null);
          if (bStart != null && bEnd != null && BookingRulesConfig.intervalsOverlap(candStart, candStart + candDur, bStart, bEnd)) {
            return true;
          }
        }
        for (final occ in _doctorAvailability!.occupiedIntervals) {
          final oStart = int.tryParse(occ['startMin']?.toString() ?? '');
          final oEnd = int.tryParse(occ['occupiedEndMin']?.toString() ?? '');
          if (oStart != null && oEnd != null && BookingRulesConfig.intervalsOverlap(candStart, candEnd, oStart, oEnd)) {
            return true;
          }
        }
      }
    }

    for (final req in _patientService.requests) {
      final s = req.status.toUpperCase();
      if (s == 'CANCELLED' || s == 'REJECTED' || s == 'NO_SHOW') continue;
      final reqDocId = req.assignedDoctorId ?? '';
      final reqDate = req.confirmedDate?.split('T').first ?? '';
      final reqSlot = (req.confirmedTimeSlot ?? '').trim();

      if ((reqDocId == docId || req.assignedDoctorName == _selectedDoctor!.name) && reqDate == dateStr) {
        if (reqSlot.toLowerCase() == slot.toLowerCase()) {
          return true;
        }
        if (candStart != null && candEnd != null) {
          final existStart = BookingRulesConfig.parseClockSlotMinutes(reqSlot);
          if (existStart != null) {
            final existDur = req.durationMinutes ?? BookingRulesConfig.durationForMode(req.displayConsultationMode);
            final existBuf = req.bufferMinutes ?? BookingRulesConfig.bufferForMode(req.displayConsultationMode);
            final existEnd = existStart + existDur + existBuf + req.delayMinutes;
            if (BookingRulesConfig.intervalsOverlap(candStart, candEnd, existStart, existEnd)) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  String _formatDate(DateTime dt) {
    return PatientLocaleService().formatDate(dt);
  }

  @override
  Widget build(BuildContext context) {
    return PatientLocaleScope(
      child: Builder(
        builder: (context) {
          final l10n = context.pl10n;
          return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 680),
        child: Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: Colors.white,
            elevation: 0,
            leading: _currentStep < 5
                ? IconButton(
                    icon: const Icon(Icons.arrow_back_rounded, color: AppTheme.textDark),
                    onPressed: () {
                      if (_currentStep == 1 ||
                          (_currentStep == 2 && widget.preselectedDoctor != null)) {
                        Navigator.of(context).pop();
                        return;
                      }
                      if (_currentStep == 3) {
                        unawaited(_releaseActiveLock());
                      }
                      setState(() {
                        _currentStep--;
                        _errorMessage = null;
                      });
                    },
                  )
                : null,
            title: Text(
              _currentStep == 5
                  ? l10n.t('status_confirmed')
                  : '${l10n.t('book_consultation')} ($_currentStep/4)',
              style: const TextStyle(
                color: AppTheme.textDark,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(4),
              child: LinearProgressIndicator(
                value: _currentStep == 5 ? 1.0 : (_currentStep / 4.0),
                backgroundColor: const Color(0xFFF1F5F9),
                valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.primaryBlue),
                minHeight: 3,
              ),
            ),
          ),
          body: SafeArea(
            top: false,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: _buildCurrentStepView(),
            ),
          ),
        ),
      ),
    );
        },
      ),
    );
  }

  Widget _buildCurrentStepView() {
    switch (_currentStep) {
      case 1:
        return _buildStep1SelectDoctor();
      case 2:
        return _buildStep2SelectDateAndSlot();
      case 3:
        return _buildStep3ReasonAndSymptoms();
      case 4:
        return _buildStep4ReviewAndConfirm();
      case 5:
        return _buildStep5Success();
      default:
        return const SizedBox.shrink();
    }
  }

  // ==========================================
  // STEP 1: SELECT DOCTOR
  // ==========================================
  Widget _buildStep1SelectDoctor() {
    final preselectedClinic = widget.preselectedClinic;
    final knownClinics = _patientService.allClinics;
    final localAvailableDoctors = preselectedClinic != null
        ? _patientService
            .getDoctorsForClinic(preselectedClinic)
            .where((d) => d.isAvailable && d.isPubliclyEligible)
            .toList()
        : _patientService.availableDoctors
            .where((d) => d.isPubliclyEligible)
            .toList();

    final query = _doctorSearchQuery.trim();
    final candidateMap = <String, DoctorModel>{};
    void addDoctorUnique(DoctorModel doc) {
      if (!doc.isAvailable || !doc.isPubliclyEligible) return;
      if (preselectedClinic != null) {
        final clinicDocs = _patientService.getDoctorsForClinic(preselectedClinic);
        final belongsToPreselected = clinicDocs.any(
          (cd) =>
              (doc.id.isNotEmpty && cd.id == doc.id) ||
              (doc.userId.isNotEmpty && cd.userId == doc.userId),
        );
        if (!belongsToPreselected) return;
      }
      final key = doc.id.trim().isNotEmpty
          ? 'id:${doc.id.trim()}'
          : (doc.userId.trim().isNotEmpty
              ? 'uid:${doc.userId.trim()}'
              : 'name:${doc.displayFullName.toLowerCase()}|${doc.specialty.toLowerCase()}');
      candidateMap.putIfAbsent(key, () => doc);
    }

    if (query.isEmpty) {
      for (final d in localAvailableDoctors) {
        addDoctorUnique(d);
      }
    } else {
      // 1. Local multi-field match (Doctor name, Specialty, Clinic name, Clinic mobile, Pincode)
      for (final d in localAvailableDoctors) {
        if (DoctorSearchHelper.matchesDoctorModel(
          d,
          query,
          knownClinics: knownClinics,
        )) {
          addDoctorUnique(d);
        }
      }
      // 2. Local Clinic match -> associated doctors (handles clinic mobile number & clinic pincode)
      for (final clinic in knownClinics) {
        if (DoctorSearchHelper.matchesClinicModel(clinic, query)) {
          for (final d in _patientService.getDoctorsForClinic(clinic)) {
            addDoctorUnique(d);
          }
        }
      }
      // 3. Authoritative Backend Search match (handles privacy-protected Doctor mobile number + remote clinics/pincodes)
      if (_backendFilteredDoctors != null) {
        for (final d in _backendFilteredDoctors!) {
          addDoctorUnique(d);
        }
      }
      if (_backendFilteredClinics != null) {
        for (final clinic in _backendFilteredClinics!) {
          for (final d in _patientService.getDoctorsForClinic(clinic)) {
            addDoctorUnique(d);
          }
        }
      }
    }

    final filteredDoctors = candidateMap.values.where((doc) {
      if (_strictConsultationModeFilter && !doc.onlineConsultationEnabled) {
        return false;
      }
      if (!doc.onlineConsultationEnabled && !doc.inPersonConsultationEnabled) {
        return false;
      }
      return MedicalSpecialtyModel.matchesSpecialtyFilter(
        doc.specialty,
        _selectedSpecialtyFilter,
        specialties: _patientService.specialties,
      );
    }).toList();

    return Column(
      children: [
        if (preselectedClinic != null)
          Container(
            key: Key('book_visit_selected_clinic_banner_${preselectedClinic.id}'),
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.gsNavy.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.16)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(Icons.local_hospital_rounded, size: 18, color: AppTheme.gsNavy),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        preselectedClinic.clinicName.isNotEmpty ? preselectedClinic.clinicName : 'Selected Clinic',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (preselectedClinic.displayAddress.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          preselectedClinic.displayAddress,
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        // Search & Filter header
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('book_consultation_doctor_search_field'),
                controller: _doctorSearchController,
                decoration: InputDecoration(
                  hintText: PatientLocaleService().t('search_doctor_hint'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 20, color: AppTheme.textMuted),
                  suffixIcon: _doctorSearchQuery.isNotEmpty
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_isSearchingDoctors)
                              const Padding(
                                padding: EdgeInsets.only(right: 4),
                                child: SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 1.8),
                                ),
                              ),
                            IconButton(
                              key: const Key('book_consultation_clear_search_btn'),
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close_rounded, size: 18, color: AppTheme.textMuted),
                              onPressed: _clearDoctorSearch,
                            ),
                          ],
                        )
                      : null,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
                onChanged: _onDoctorSearchChanged,
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 32,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _specialtyFilters.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final spec = _specialtyFilters[idx];
                    final isSelected = _selectedSpecialtyFilter == spec;
                    return ChoiceChip(
                      label: Text(spec),
                      selected: isSelected,
                      checkmarkColor: Colors.white,
                      labelStyle: TextStyle(
                        fontSize: 11,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        color: isSelected ? Colors.white : AppTheme.textDark,
                      ),
                      selectedColor: AppTheme.primaryBlue,
                      backgroundColor: const Color(0xFFF1F5F9),
                      side: BorderSide.none,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      onSelected: (_) => setState(() => _selectedSpecialtyFilter = spec),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFFE2E8F0)),

        // Doctor Cards List
        Expanded(
          child: filteredDoctors.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.person_search_rounded, size: 40, color: AppTheme.textMuted),
                        const SizedBox(height: 8),
                        Text(PatientLocaleService().t('no_doctors_found'),
                          style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Try clearing your search or selecting "All" specialties.',
                          style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: filteredDoctors.length,
                  itemBuilder: (context, idx) {
                    final doc = filteredDoctors[idx];
                    final isSelected = _selectedDoctor?.id == doc.id;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0x14012A58) : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected ? AppTheme.primaryBlue : const Color(0xFFE2E8F0),
                          width: isSelected ? 1.5 : 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.02),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          setState(() {
                            final nextDoc = SelectionToggleHelper.toggleSingle<DoctorModel>(
                              current: _selectedDoctor,
                              tapped: doc,
                              idOf: (d) => d.id.trim().isNotEmpty ? d.id : d.userId,
                            );
                            _selectedDoctor = nextDoc;
                            if (nextDoc == null) {
                              _selectedClinicId = '';
                              _selectedClinicName = '';
                              _selectedTimeSlot = null;
                              return;
                            }
                            _syncSelectedClinicForDoctor(nextDoc);
                            _syncConsultationModeForDoctor(nextDoc);
                            _selectedCategory = _categories.first;
                            _selectedTimeSlot = null; // reset slot on doctor change
                          });
                          _loadDoctorAvailability();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Builder(
                            builder: (context) {
                              final docClinics = _resolveDoctorClinics(doc);
                              final primaryClinicName = docClinics.isNotEmpty
                                  ? (docClinics.first['clinicName'] ?? '').trim()
                                  : doc.clinicName.trim();
                              final extraClinicCount = docClinics.length > 1 ? docClinics.length - 1 : 0;
                              final clinicLine = primaryClinicName.isEmpty
                                  ? ''
                                  : (extraClinicCount > 0
                                      ? '$primaryClinicName (+$extraClinicCount more)'
                                      : primaryClinicName);
                              final distinctDept = (doc.department.trim().isNotEmpty &&
                                      doc.department.trim().toLowerCase() != doc.specialty.trim().toLowerCase())
                                  ? doc.department.trim()
                                  : '';
                              final rawFee = doc.consultationFee.trim();
                              final formattedFee = (rawFee.isEmpty ||
                                      rawFee.toLowerCase() == 'null' ||
                                      rawFee.toLowerCase() == 'undefined')
                                  ? ''
                                  : (RegExp(r'^\d+(?:\.\d+)?$').hasMatch(rawFee)
                                      ? '₹$rawFee'
                                      : rawFee);
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildDoctorAvatar(doc, radius: 22, fontSize: 16),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                doc.displayFullName,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 14,
                                                  color: AppTheme.textDark,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (isSelected)
                                              const Icon(Icons.check_circle_rounded, color: AppTheme.primaryBlue, size: 20),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0x14012A58),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                doc.specialty,
                                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF012A58)),
                                              ),
                                            ),
                                            if (distinctDept.isNotEmpty)
                                              Text(
                                                distinctDept,
                                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                                              ),
                                            if (doc.experienceYears > 0)
                                              Text(
                                                '${doc.experienceYears}+ Yrs exp',
                                                style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                              ),
                                            if (formattedFee.isNotEmpty)
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFF1F5F9),
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  formattedFee,
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppTheme.textDark,
                                                  ),
                                                ),
                                              ),
                                            if (doc.onlineConsultationEnabled)
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFEFF6FF),
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: const Text(
                                                  'Online',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFF1D4ED8),
                                                  ),
                                                ),
                                              ),
                                            if (doc.inPersonConsultationEnabled)
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFECFDF5),
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: const Text(
                                                  'In-Person',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFF047857),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        if (clinicLine.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Row(
                                            children: [
                                              const Icon(Icons.local_hospital_outlined, size: 13, color: AppTheme.textMuted),
                                              const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  clinicLine,
                                                  style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),

        // Bottom Continue button
        Container(
          padding: const EdgeInsets.all(16),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _selectedDoctor == null
                  ? null
                  : () {
                      setState(() => _currentStep = 2);
                      _loadDoctorAvailability();
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(PatientLocaleService().t('next_select_date_time'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            ),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // STEP 2: SELECT DATE & TIME SLOT
  // ==========================================
  Widget _buildStep2SelectDateAndSlot() {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Doctor summary banner
          if (_selectedDoctor != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0x14012A58),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0x40012A58)),
              ),
              child: Row(
                children: [
                  _buildDoctorAvatar(_selectedDoctor!, radius: 18, fontSize: 13),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _selectedDoctor!.displayFullName,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF012A58)),
                        ),
                        Text(
                          '${_selectedDoctor!.specialty} • ${_effectiveSelectedClinicName.isNotEmpty ? _effectiveSelectedClinicName : "GS HEALTH Clinic"}',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF012A58)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _currentStep = 1),
                    child: Text(PatientLocaleService().t('change'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Builder(
              builder: (context) {
                if (widget.preselectedClinic != null || _selectedConsultationMode == 'Online') {
                  return const SizedBox.shrink();
                }
                final docClinics = _resolveDoctorClinics(_selectedDoctor!);
                if (docClinics.length <= 1) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Select Clinic',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
                    ),
                    const SizedBox(height: 8),
                    ...docClinics.map((c) {
                      final cid = (c['clinicId'] ?? '').trim();
                      final cname = (c['clinicName'] ?? '').trim();
                      final caddr = (c['clinicAddress'] ?? c['city'] ?? '').trim();
                      final isChosen = (cid.isNotEmpty && cid == _effectiveSelectedClinicId) ||
                          (cid.isEmpty && cname.toLowerCase() == _effectiveSelectedClinicName.toLowerCase());
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: InkWell(
                          key: Key('booking_select_clinic_${cid.isNotEmpty ? cid : cname}'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            setState(() {
                              if ((_selectedClinicId ?? '').trim() == cid.trim() && cid.trim().isNotEmpty) {
                                _selectedClinicId = '';
                                _selectedClinicName = '';
                              } else {
                                _selectedClinicId = cid;
                                _selectedClinicName = cname;
                              }
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: isChosen ? const Color(0x14012A58) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isChosen ? AppTheme.primaryBlue : const Color(0xFFCBD5E1),
                                width: isChosen ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.local_hospital_outlined,
                                  size: 16,
                                  color: isChosen ? AppTheme.primaryBlue : AppTheme.textMuted,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        cname,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.textDark,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (caddr.isNotEmpty)
                                        Text(
                                          caddr,
                                          style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                    ],
                                  ),
                                ),
                                if (isChosen)
                                  const Icon(Icons.check_circle_rounded, size: 18, color: AppTheme.primaryBlue),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                  ],
                );
              },
            ),
          ],

          // Consultation Mode Selector (In-Person vs Online) — respects doctor's supported modes
          Text(PatientLocaleService().t('consultation_type'),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
          ),
          const SizedBox(height: 8),
          Builder(
            builder: (context) {
              final bool supportsInPerson = _selectedDoctor?.inPersonConsultationEnabled ?? true;
              final bool supportsOnline = _selectedDoctor?.onlineConsultationEnabled ?? true;
              return Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const Key('booking_mode_in_person'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: !supportsInPerson
                          ? null
                          : () {
                              setState(() {
                                _selectedConsultationMode = 'In-Person';
                                _selectedTimeSlot = null;
                              });
                              _loadDoctorAvailability();
                            },
                      child: Opacity(
                        opacity: supportsInPerson ? 1.0 : 0.45,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                          decoration: BoxDecoration(
                            color: !supportsInPerson
                                ? const Color(0xFFF1F5F9)
                                : (_selectedConsultationMode == 'In-Person'
                                    ? AppTheme.primaryBlue
                                    : const Color(0xFFF8FAFC)),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: !supportsInPerson
                                  ? const Color(0xFFE2E8F0)
                                  : (_selectedConsultationMode == 'In-Person'
                                      ? AppTheme.primaryBlue
                                      : const Color(0xFFCBD5E1)),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.local_hospital_outlined,
                                size: 16,
                                color: !supportsInPerson
                                    ? const Color(0xFF94A3B8)
                                    : (_selectedConsultationMode == 'In-Person' ? Colors.white : AppTheme.primaryBlue),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  supportsInPerson ? 'In-Person' : 'In-Person (Off)',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.bold,
                                    color: !supportsInPerson
                                        ? const Color(0xFF94A3B8)
                                        : (_selectedConsultationMode == 'In-Person' ? Colors.white : AppTheme.textDark),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      key: const Key('booking_mode_online'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: !supportsOnline
                          ? null
                          : () {
                              setState(() {
                                _selectedConsultationMode = 'Online';
                                _selectedTimeSlot = null;
                              });
                              _loadDoctorAvailability();
                            },
                      child: Opacity(
                        opacity: supportsOnline ? 1.0 : 0.45,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                          decoration: BoxDecoration(
                            color: !supportsOnline
                                ? const Color(0xFFF1F5F9)
                                : (_selectedConsultationMode == 'Online'
                                    ? AppTheme.primaryBlue
                                    : const Color(0xFFF8FAFC)),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: !supportsOnline
                                  ? const Color(0xFFE2E8F0)
                                  : (_selectedConsultationMode == 'Online'
                                      ? AppTheme.primaryBlue
                                      : const Color(0xFFCBD5E1)),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.videocam_outlined,
                                size: 16,
                                color: !supportsOnline
                                    ? const Color(0xFF94A3B8)
                                    : (_selectedConsultationMode == 'Online' ? Colors.white : AppTheme.primaryBlue),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  supportsOnline ? 'Online Consultation' : 'Online (Off)',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.bold,
                                    color: !supportsOnline
                                        ? const Color(0xFF94A3B8)
                                        : (_selectedConsultationMode == 'Online' ? Colors.white : AppTheme.textDark),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          Container(
            key: const Key('booking_hybrid_duration_hint'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                const Icon(Icons.schedule_rounded, size: 14, color: AppTheme.gsNavy),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    () {
                      final avail = _doctorAvailability;
                      final modeMatches = avail != null &&
                          avail.consultationType.toLowerCase() == _selectedConsultationMode.toLowerCase();
                      final dur = modeMatches
                          ? avail.consultationDurationMinutes
                          : BookingRulesConfig.durationForMode(_selectedConsultationMode);
                      final buf = modeMatches
                          ? avail.bufferMinutes
                          : BookingRulesConfig.bufferForMode(_selectedConsultationMode);
                      final hoursPart = (modeMatches && avail.startTime.isNotEmpty && avail.endTime.isNotEmpty)
                          ? ' • Hours: ${avail.startTime}–${avail.endTime}'
                          : '';
                      return '$_selectedConsultationMode duration: $dur mins (+${buf}m buffer)$hoursPart';
                    }(),
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (!_doctorSupportsConsultationMode(_selectedDoctor, _selectedConsultationMode)) ...[
            const SizedBox(height: 8),
            Container(
              key: const Key('booking_unsupported_mode_warning'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFCA5A5)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, size: 16, color: Color(0xFFDC2626)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _unsupportedModeErrorMessage(_selectedConsultationMode),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          // Date Selection Section
          Text(PatientLocaleService().t('select_appt_date_step'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark)),
          const SizedBox(height: 8),

          // Horizontal Date Selector (Today + Next 14 Days)
          SizedBox(
            height: 78,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: 15,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final nowRef = BookingRulesConfig.debugNowOverride ?? DateTime.now();
                final baseDay = DateTime(nowRef.year, nowRef.month, nowRef.day);
                final date = baseDay.add(Duration(days: idx));
                final dKey = _formatDateIsoLocal(date);
                final isDateBlocked = _configuredDateMap[dKey]?.isBlocked == true;
                final isSelected = date.year == _selectedDate.year &&
                    date.month == _selectedDate.month &&
                    date.day == _selectedDate.day;
                const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

                return InkWell(
                  onTap: () {
                    setState(() {
                      _selectedDate = date;
                      _selectedTimeSlot = null; // reset slot on date change
                    });
                    _loadDoctorAvailability();
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 58,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? (isDateBlocked ? const Color(0xFFFE3434) : AppTheme.primaryBlue)
                          : (isDateBlocked ? const Color(0x14FE3434) : const Color(0xFFF8FAFC)),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSelected
                            ? (isDateBlocked ? const Color(0xFFFE3434) : AppTheme.primaryBlue)
                            : (isDateBlocked ? const Color(0x40FE3434) : const Color(0xFFE2E8F0)),
                        width: isSelected ? 1.5 : 1,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          weekdays[date.weekday - 1],
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: isSelected
                                ? Colors.white.withValues(alpha: 0.9)
                                : (isDateBlocked ? const Color(0xFFFE3434) : AppTheme.textMuted),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          date.day.toString().padLeft(2, '0'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: isSelected
                                ? Colors.white
                                : (isDateBlocked ? const Color(0xFFFE3434) : AppTheme.textDark),
                          ),
                        ),
                        if (isDateBlocked)
                          Text(PatientLocaleService().t('blocked'),
                            style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.bold,
                              color: isSelected ? Colors.white : const Color(0xFFFE3434),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Selected Date: ${_formatDate(_selectedDate)}',
            style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
          ),
          const SizedBox(height: 20),

          // Time Slot Selection Section
          Row(
            children: [
              Expanded(
                child: Text(PatientLocaleService().t('select_slot_step'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                key: const Key('booking_refresh_slots_btn'),
                tooltip: PatientLocaleService().t('refresh_live_slots'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(),
                padding: const EdgeInsets.all(4),
                icon: const Icon(Icons.refresh_rounded, size: 18, color: AppTheme.primaryBlue),
                onPressed: _isLoadingSlots ? null : () => _loadDoctorAvailability(silent: true),
              ),
            ],
          ),
          if (_slotRefreshNotice != null) ...[
            const SizedBox(height: 6),
            Container(
              key: const Key('booking_slot_unavailable_notice'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFED7AA)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFFC2410C)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _slotRefreshNotice!,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF9A3412)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),

          if (_isLoadingSlots)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Column(
                  children: [
                    const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(height: 8),
                    Text(PatientLocaleService().t('fetching_availability'), style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                  ],
                ),
              ),
            )
          else if (_doctorAvailability != null && _doctorAvailability!.isBlocked)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0x14FE3434),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0x40FE3434)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.block_rounded, color: Color(0xFFFE3434), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Doctor is unavailable on this date (${_doctorAvailability!.blockedReason ?? "Doctor on Leave / Clinic Closed"}). Please choose another date.',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFFE3434)),
                    ),
                  ),
                ],
              ),
            )
          else if (BookingRulesConfig.filterBookableSlotsForDate(
                _selectedDate,
                _doctorAvailability?.allSlots ?? const <String>[],
              ).isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event_busy_rounded, color: AppTheme.textMuted, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'No bookable slots remaining for this date (minimum ${BookingRulesConfig.minAdvanceBookingMinutes}-minute advance booking applies). Please select another date.',
                      style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                    ),
                  ),
                ],
              ),
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: () {
                final avail = _doctorAvailability!;
                final releasedTimes = avail.releasedSlots
                    .map((r) => (r['startTime'] ?? r['start_time'] ?? '').toString().trim())
                    .where((s) => s.isNotEmpty)
                    .toList();
                final regularBookable = BookingRulesConfig.filterBookableSlotsForDate(
                  _selectedDate,
                  avail.allSlots,
                );
                final displaySlots = <String>[...regularBookable];
                for (final rt in releasedTimes) {
                  if (!displaySlots.any((s) => s.trim().toLowerCase() == rt.toLowerCase())) {
                    displaySlots.insert(0, rt);
                  }
                }
                return displaySlots.map((slot) {
                  final releasedId = _findReleasedSlotIdForTime(slot);
                  final isReleased = releasedId != null;
                  final isLockedByOther = avail.lockedSlots.any((l) => l.trim().toLowerCase() == slot.trim().toLowerCase());
                  final isBooked = isLockedByOther ||
                      avail.bookedSlots.any((b) => b.trim().toLowerCase() == slot.trim().toLowerCase()) ||
                      (!isReleased && _isSlotBooked(slot));
                  final isSelected = _selectedTimeSlot == slot;

                  return SizedBox(
                    width: 142,
                    child: InkWell(
                      key: isReleased ? Key('released_slot_chip_${slot.replaceAll(' ', '_')}') : null,
                      onTap: isBooked
                          ? null
                          : () => setState(() {
                                _selectedTimeSlot = slot;
                                _selectedReleasedSlotId = releasedId;
                              }),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                        decoration: BoxDecoration(
                          color: isBooked
                              ? const Color(0xFFF1F5F9)
                              : isSelected
                                  ? AppTheme.primaryBlue
                                  : (isReleased ? const Color(0xFFECFDF5) : Colors.white),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isBooked
                                ? const Color(0xFFE2E8F0)
                                : isSelected
                                    ? AppTheme.primaryBlue
                                    : (isReleased ? const Color(0xFF10B981) : const Color(0xFFCBD5E1)),
                            width: isReleased && !isBooked ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              isBooked
                                  ? Icons.block_rounded
                                  : isSelected
                                      ? Icons.check_circle_rounded
                                      : (isReleased ? Icons.bolt_rounded : Icons.access_time_rounded),
                              size: 14,
                              color: isBooked
                                  ? const Color(0xFF94A3B8)
                                  : isSelected
                                      ? Colors.white
                                      : (isReleased ? const Color(0xFF059669) : AppTheme.primaryBlue),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                isReleased && !isBooked ? '$slot • Early' : slot,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: isBooked
                                      ? const Color(0xFF94A3B8)
                                      : isSelected
                                          ? Colors.white
                                          : (isReleased ? const Color(0xFF065F46) : AppTheme.textDark),
                                  decoration: isBooked ? TextDecoration.lineThrough : null,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList();
              }(),
            ),
          const SizedBox(height: 18),

          // Next button (Acquires temporary slot lock before proceeding!)
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              key: const Key('booking_next_to_reason_btn'),
              onPressed: (_selectedTimeSlot == null || (_doctorAvailability?.isBlocked ?? false) || _isAcquiringLock)
                  ? null
                  : _acquireLockAndProceedToStep3,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(
                _isAcquiringLock ? 'Reserving Slot...' : 'Next: Reason for Visit',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Earlier-Slot Notification Opt-In Preference Card
          Container(
            key: const Key('booking_earlier_slot_pref_card'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                const Icon(Icons.notifications_active_outlined, size: 18, color: AppTheme.primaryBlue),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(PatientLocaleService().t('notify_earlier_slot'),
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const Text(
                        'Get instant alerts when the doctor finishes early',
                        style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Switch(
                  key: const Key('booking_notify_earlier_slots_switch'),
                  value: _notifyEarlierSlots,
                  activeThumbColor: AppTheme.primaryBlue,
                  onChanged: _isSavingNotifPref ? null : _toggleEarlierSlotNotification,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // STEP 3: REASON & SYMPTOMS
  // ==========================================
  Widget _buildStep3ReasonAndSymptoms() {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(PatientLocaleService().t('consultation_reason'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark)),
          const SizedBox(height: 8),

          DropdownButtonFormField<String>(
            key: ValueKey('booking_category_${_activeClinicalProfile.code}'),
            initialValue: _categories.contains(_selectedCategory) ? _selectedCategory : _categories.first,
            isExpanded: true,
            decoration: InputDecoration(
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
            ),
            items: _categories.map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis))).toList(),
            onChanged: (val) => setState(() => _selectedCategory = val ?? _selectedCategory),
          ),
          const SizedBox(height: 16),

          Text(PatientLocaleService().t('symptoms_notes'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark)),
          const SizedBox(height: 8),

          TextField(
            controller: _symptomsController,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: _activeClinicalProfile.symptomHint,
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              contentPadding: const EdgeInsets.all(12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
            ),
          ),
          const SizedBox(height: 16),

          Text(PatientLocaleService().t('pain_severity_level'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark)),
          const SizedBox(height: 8),

          Row(
            children: ['Mild', 'Moderate', 'Severe'].map((sev) {
              final isSelected = _selectedSeverity == sev;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    onTap: () => setState(() => _selectedSeverity = sev),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? (sev == 'Severe' ? const Color(0x14FE3434) : sev == 'Moderate' ? const Color(0x14FE3434) : const Color(0x14012A58))
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? (sev == 'Severe' ? const Color(0xFFFE3434) : sev == 'Moderate' ? const Color(0xFFFE3434) : const Color(0xFFFE3434))
                              : const Color(0xFFCBD5E1),
                          width: isSelected ? 1.5 : 1,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          sev,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                            color: isSelected
                                ? (sev == 'Severe' ? const Color(0xFFFE3434) : sev == 'Moderate' ? const Color(0xFFFE3434) : const Color(0xFF012A58))
                                : AppTheme.textDark,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 24),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => setState(() => _currentStep = 4),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(PatientLocaleService().t('next_review_booking'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // STEP 4: REVIEW & CONFIRM
  // ==========================================
  Widget _buildStep4ReviewAndConfirm() {
    final patient = _patientService.currentPatient;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(PatientLocaleService().t('review_appointment_details'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
          const SizedBox(height: 12),

          if (_activeSlotLock != null && _lockSecondsRemaining > 0) ...[
            Container(
              key: const Key('booking_slot_lock_banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.lock_clock_rounded, size: 16, color: Color(0xFF047857)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Slot reserved for ${_formatCountdown(_lockSecondsRemaining)} — confirm before timer expires',
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF065F46)),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          if (_errorMessage != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0x14FE3434),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0x40FE3434)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, color: Color(0xFFFE3434), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(fontSize: 12, color: Color(0xFFFE3434)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Detailed Summary Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Column(
              children: [
                _buildSummaryRow(
                  icon: Icons.person_rounded,
                  label: 'Doctor',
                  value: _selectedDoctor?.displayFullName ?? 'Attending Specialist',
                  subValue: _selectedDoctor?.specialty,
                ),
                const Divider(height: 18, color: Color(0xFFF1F5F9)),
                _buildSummaryRow(
                  icon: _selectedConsultationMode == 'Online'
                      ? Icons.videocam_rounded
                      : Icons.local_hospital_rounded,
                  label: PatientLocaleService().t('consultation_mode'),
                  value: _selectedConsultationMode == 'Online'
                      ? PatientLocaleService().t('online_consultation')
                      : PatientLocaleService().t('in_person_consultation'),
                  subValue: _effectiveSelectedClinicName.isNotEmpty
                      ? _effectiveSelectedClinicName
                      : null,
                ),
                const Divider(height: 18, color: Color(0xFFF1F5F9)),
                _buildSummaryRow(
                  icon: Icons.calendar_today_rounded,
                  label: '${PatientLocaleService().t('date')} & ${PatientLocaleService().t('time_slot')}',
                  value: _formatDate(_selectedDate),
                  subValue: PatientLocaleService().formatTimeSlot(_selectedTimeSlot ?? ''),
                ),
                const Divider(height: 18, color: Color(0xFFF1F5F9)),
                _buildSummaryRow(
                  icon: Icons.medical_services_rounded,
                  label: PatientLocaleService().t('treatment_problem'),
                  value: _selectedCategory,
                  subValue: _symptomsController.text.trim().isNotEmpty
                      ? _symptomsController.text.trim()
                      : '${PatientLocaleService().t('severity')}: $_selectedSeverity',
                ),
                const Divider(height: 18, color: Color(0xFFF1F5F9)),
                _buildSummaryRow(
                  icon: Icons.account_circle_rounded,
                  label: PatientLocaleService().t('patient_default_name'),
                  value: () {
                    final sessName = SessionService().currentSession?.name?.trim() ?? '';
                    if (patient.hasValidFullName) return patient.name.trim();
                    if (sessName.isNotEmpty && sessName.toLowerCase() != 'patient') return sessName;
                    return patient.name.trim().isNotEmpty
                        ? patient.name.trim()
                        : PatientLocaleService().t('patient_default_name');
                  }(),
                  subValue: patient.phone.isNotEmpty
                      ? patient.phone
                      : (SessionService().currentSession?.phone?.isNotEmpty == true
                          ? SessionService().currentSession!.phone
                          : null),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Confirm button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isSubmitting ? null : _submitBooking,
              icon: _isSubmitting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.check_circle_rounded, size: 18),
              label: Text(
                _isSubmitting
                    ? PatientLocaleService().t('confirming_booking')
                    : PatientLocaleService().t('confirm_and_book'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                overflow: TextOverflow.ellipsis,
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryRow({
    required IconData icon,
    required String label,
    required String value,
    String? subValue,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: AppTheme.primaryBlue.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: AppTheme.primaryBlue, size: 16),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
              const SizedBox(height: 1),
              Text(value, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark)),
              if (subValue != null && subValue.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(subValue, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // STEP 5: SUCCESS CONFIRMATION
  // ==========================================
  Widget _buildStep5Success() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0x14012A58),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0x40012A58), width: 2),
              ),
              child: const Icon(Icons.check_rounded, color: Color(0xFF012A58), size: 48),
            ),
            const SizedBox(height: 18),
            Text(
              PatientLocaleService().t('appointment_booked_msg'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 19, color: AppTheme.textDark),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              '${_selectedDoctor?.displayFullName ?? ""} • ${_formatDate(_selectedDate)} • ${PatientLocaleService().formatTimeSlot(_selectedTimeSlot ?? "")}',
              style: const TextStyle(fontSize: 13, color: AppTheme.textMuted, height: 1.4),
              textAlign: TextAlign.center,
            ),
            if (_selectedConsultationMode == 'Online') ...[
              const SizedBox(height: 14),
              Container(
                key: const Key('booking_confirmed_online_access_badge'),
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFE0F2FE),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF7DD3FC)),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.videocam_rounded, size: 18, color: Color(0xFF0284C7)),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(PatientLocaleService().t('video_consultation_enabled'),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0369A1),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'You can join the live video & chat consultation room directly from My Visits at your scheduled slot.',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF0C4A6E), height: 1.3),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const Key('booking_confirmed_open_online_consultation_btn'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onBookingSuccess?.call();
                        },
                        icon: const Icon(Icons.video_call_rounded, size: 17),
                        label: Text(PatientLocaleService().t('access_video_room'),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF0284C7),
                          side: const BorderSide(color: Color(0xFF0284C7), width: 1.3),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onBookingSuccess?.call();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(PatientLocaleService().t('view_in_my_appointments'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Submission handler (Atomic confirmation using active slot lock + releasedSlotId)
  Future<void> _submitBooking() async {
    if (_selectedDoctor == null || _selectedTimeSlot == null) return;
    if (!_doctorSupportsConsultationMode(_selectedDoctor, _selectedConsultationMode)) {
      setState(() {
        _errorMessage = _unsupportedModeErrorMessage(_selectedConsultationMode);
      });
      return;
    }
    if (_activeSlotLock != null && _activeSlotLock!.isExpired) {
      await _releaseActiveLock();
      if (!mounted) return;
      setState(() {
        _currentStep = 2;
        _selectedTimeSlot = null;
        _selectedReleasedSlotId = null;
        _slotRefreshNotice = 'Your temporary slot reservation expired. Please select a time slot again.';
      });
      unawaited(_loadDoctorAvailability(silent: true));
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final docId = _selectedDoctor!.id.isNotEmpty ? _selectedDoctor!.id : _selectedDoctor!.userId;
    final dateStr = _selectedDate.toIso8601String();
    final lockId = _activeSlotLock?.lockId;
    final releasedId = _selectedReleasedSlotId;

    try {
      final res = await _patientService.bookAppointment(
        dentistId: docId,
        clinicId: _effectiveSelectedClinicId,
        date: dateStr,
        timeSlot: _selectedTimeSlot!,
        treatment: _selectedCategory,
        consultationMode: _selectedConsultationMode,
        symptoms: _symptomsController.text.trim(),
        lockId: lockId,
        releasedSlotId: releasedId,
        requireLock: lockId != null || releasedId != null,
      );

      if (!mounted) return;

      if (res['success'] == true) {
        _lockCountdownTimer?.cancel();
        _activeSlotLock = null;
        _lockSecondsRemaining = 0;
        setState(() {
          _isSubmitting = false;
          _currentStep = 5; // Move to Success Step
        });
      } else {
        final reason = (res['reason'] ?? '').toString().toUpperCase();
        final isLockOrSlotGone = reason == 'LOCK_REQUIRED' ||
            reason == 'LOCK_MISMATCH_OR_EXPIRED' ||
            reason == 'RELEASED_SLOT_UNAVAILABLE' ||
            reason == 'RELEASED_SLOT_LOCK_MISMATCH' ||
            reason == 'SLOT_LOCKED' ||
            res['conflict'] == true;
        if (isLockOrSlotGone) {
          await _releaseActiveLock();
          if (!mounted) return;
          setState(() {
            _isSubmitting = false;
            _currentStep = 2;
            _selectedTimeSlot = null;
            _selectedReleasedSlotId = null;
            _slotRefreshNotice = res['message']?.toString() ??
                'This slot is no longer available. Please select another time.';
          });
          unawaited(_loadDoctorAvailability(silent: true));
        } else {
          setState(() {
            _isSubmitting = false;
            _errorMessage = res['message']?.toString() ?? 'Unable to confirm booking. Please try another time slot.';
          });
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Booking failed: $e';
      });
    }
  }
}

