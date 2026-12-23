import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/utils/clinic_directions_helper.dart';
import '../../../../core/utils/doctor_search_helper.dart';
import '../../../auth/presentation/widgets/gs_health_registration_view.dart' show kGsHealthLanguages;
import '../widgets/book_consultation_fab.dart';
import '../widgets/book_visit_flow_dialog.dart';
import '../widgets/favourite_doctor_refer_dialog.dart';
import 'doctor_profile_screen.dart';
import 'patient_clinic_profile_screen.dart';

class FindDoctorsScreen extends StatefulWidget {
  final int initialTabFilter; // 0 = All Doctors, 1 = My Favourite Doctors
  final String initialSpecialty;
  final String initialLanguage;
  final String initialConsultationMode; // 'All', 'Online', or 'Offline' / 'In-Person'
  final bool isSpecialtyPage;
  final bool isAdminView;
  final void Function(BuildContext context, DoctorModel doctor)? onAdminEditDoctor;
  final void Function(BuildContext context, DoctorModel doctor)? onAdminDeleteDoctor;
  final void Function(BuildContext context, DoctorModel doctor)? onAdminAssignDoctor;
  final VoidCallback? onAdminCreateDoctor;
  final VoidCallback? onBack;

  const FindDoctorsScreen({
    super.key,
    this.initialTabFilter = 0,
    this.initialSpecialty = 'All',
    this.initialLanguage = 'Any language',
    this.initialConsultationMode = 'All',
    this.isSpecialtyPage = false,
    this.isAdminView = false,
    this.onAdminEditDoctor,
    this.onAdminDeleteDoctor,
    this.onAdminAssignDoctor,
    this.onAdminCreateDoctor,
    this.onBack,
  });

  static String formatSpecialtyTitle(String specialty, {bool isAdminView = false, bool isSpecialtyPage = false}) {
    final clean = specialty.trim();
    if (clean.isEmpty || clean.toLowerCase() == 'all' || clean.toLowerCase() == 'all specialties') {
      return isAdminView ? 'All Doctors' : 'Find Doctors';
    }
    if (clean.toLowerCase() == 'dentistry') {
      return 'Dental Doctors';
    }
    if (clean.toLowerCase().endsWith('doctors')) {
      return clean;
    }
    return '$clean Doctors';
  }

  @override
  State<FindDoctorsScreen> createState() => _FindDoctorsScreenState();
}

class _FindDoctorsScreenState extends State<FindDoctorsScreen> {
  final PatientProblemService _patientService = PatientProblemService();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _cityFilterController = TextEditingController();
  final TextEditingController _pincodeFilterController = TextEditingController();
  final TextEditingController _languageSearchController = TextEditingController();

  late int _doctorTabFilter;
  String _searchQuery = '';
  String _cityFilter = '';
  String _pincodeFilter = '';
  late String _selectedSpecialty;
  final Set<String> _selectedLanguages = <String>{};
  List<String> _backendDoctorLanguages = [];
  List<DoctorModel>? _backendFilteredDoctors;
  List<ClinicModel>? _backendFilteredClinics;
  String _lastBackendQueryKey = '';
  int _filterRequestSeq = 0;
  Timer? _filterDebounce;
  bool _isSearchingBackend = false;
  String? _filterError;
  bool _isUsingMyLocation = false;
  bool _onlineOnlyFilter = false;
  String _selectedConsultationMode = 'All'; // 'All', 'Online', 'Offline'
  DateTime? _selectedDateFilter;
  String _selectedSlotFilter = 'Any Slot';
  bool _isSyncing = false;
  String? _syncError;
  static const int _pageSize = 20;
  int _visibleCount = _pageSize;

  static const LinearGradient _primaryGradient = LinearGradient(
    colors: [AppTheme.gsNavy, Color(0xFF012A58)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  List<String> get _availableSpecialtyOptions {
    return MedicalSpecialtyModel.sortSpecialtiesAlphabetically(
      <String>[
        'All',
        ...MedicalSpecialtyModel.coreInitialSpecialties,
        ..._patientService.activeSpecialties.map((s) => s.name),
        ..._patientService.allDoctors.map((d) => d.specialty),
        if (_selectedSpecialty.trim().isNotEmpty) _selectedSpecialty.trim(),
      ],
      pinFirst: 'All',
    );
  }

  /// Merges all canonical supported application languages with backend & registered
  /// doctor languages without duplicates, keeping English/Hindi/Telugu prioritized first.
  List<String> get _supportedAndDoctorLanguages {
    final Map<String, String> langMap = <String, String>{};
    final Set<String> canonicalKeys = <String>{};

    final canonicalSeed = <String>[
      'English',
      'Hindi',
      'Telugu',
      ...kGsHealthLanguages,
    ];
    for (final lang in canonicalSeed) {
      final key = ApiService.canonicalLanguageKey(lang);
      if (key.isNotEmpty && !ApiService.isAnyLanguageToken(key) && !langMap.containsKey(key)) {
        langMap[key] = ApiService.canonicalLanguageDisplayName(lang);
        canonicalKeys.add(key);
      }
    }

    void mergeRaw(Iterable<String> rawItems) {
      for (final raw in rawItems) {
        for (final token in ApiService.splitRawLanguages(raw)) {
          final key = ApiService.canonicalLanguageKey(token);
          if (key.isEmpty || ApiService.isAnyLanguageToken(key)) continue;
          if (!langMap.containsKey(key)) {
            langMap[key] = ApiService.canonicalLanguageDisplayName(token);
          }
        }
      }
    }

    mergeRaw(_backendDoctorLanguages);
    for (final d in _patientService.allDoctors) {
      mergeRaw(d.languages);
    }
    mergeRaw(_selectedLanguages);

    final canonicalList = <String>[];
    final customList = <String>[];
    langMap.forEach((key, value) {
      if (canonicalKeys.contains(key)) {
        canonicalList.add(value);
      } else {
        customList.add(value);
      }
    });
    customList.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return <String>[...canonicalList, ...customList];
  }

  List<String> get _availableLanguageOptions => <String>[
        'Any language',
        ..._supportedAndDoctorLanguages,
      ];

  static String _normalizeConsultationModeSelection(String rawMode) {
    final lower = rawMode.trim().toLowerCase();
    if (lower == 'online' || lower == 'online consultation') return 'Online';
    if (lower == 'offline' ||
        lower == 'in-person' ||
        lower == 'in_person' ||
        lower == 'clinic' ||
        lower.contains('offline') ||
        lower.contains('visit clinic')) {
      return 'Offline';
    }
    return 'All';
  }

  @override
  void initState() {
    super.initState();
    _doctorTabFilter = widget.initialTabFilter;
    _selectedSpecialty = widget.initialSpecialty.trim().isNotEmpty ? widget.initialSpecialty.trim() : 'All';
    _selectedConsultationMode = _normalizeConsultationModeSelection(widget.initialConsultationMode);
    if (_selectedConsultationMode == 'Online') {
      _onlineOnlyFilter = true;
    }
    final rawInitLang = widget.initialLanguage.trim();
    if (rawInitLang.isNotEmpty && rawInitLang.toLowerCase() != 'any language') {
      for (final part in rawInitLang.split(',')) {
        final clean = part.trim();
        if (clean.isNotEmpty && clean.toLowerCase() != 'any language') {
          _selectedLanguages.add(clean);
        }
      }
    }
    _patientService.addListener(_onServiceUpdated);
    _refreshDoctorsIfNeeded();
  }

  @override
  void dispose() {
    _filterDebounce?.cancel();
    _patientService.removeListener(_onServiceUpdated);
    _searchController.dispose();
    _cityFilterController.dispose();
    _pincodeFilterController.dispose();
    _languageSearchController.dispose();
    super.dispose();
  }

  void _onServiceUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  bool get _hasAnyActiveFilter {
    final specClean = _selectedSpecialty.trim().toLowerCase();
    final hasSpec = specClean.isNotEmpty && specClean != 'all' && specClean != 'all specialties';
    return _selectedLanguages.isNotEmpty ||
        _cityFilter.trim().isNotEmpty ||
        _pincodeFilter.trim().isNotEmpty ||
        _isUsingMyLocation ||
        _selectedDateFilter != null ||
        _selectedSlotFilter != 'Any Slot' ||
        hasSpec ||
        _onlineOnlyFilter ||
        _selectedConsultationMode != 'All' ||
        _searchQuery.trim().isNotEmpty;
  }

  bool get _hasActiveBackendFilters => _hasAnyActiveFilter;

  String? get _formattedSelectedDateYmd {
    if (_selectedDateFilter == null) return null;
    final d = _selectedDateFilter!;
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String get _currentBackendQueryKey {
    final sortedLangs = _selectedLanguages.toList()..sort();
    return [
      _searchQuery.trim().toLowerCase(),
      _cityFilter.trim().toLowerCase(),
      _pincodeFilter.trim().toLowerCase(),
      _selectedSpecialty.trim().toLowerCase(),
      _onlineOnlyFilter ? '1' : '0',
      _selectedConsultationMode,
      _formattedSelectedDateYmd ?? '',
      _selectedSlotFilter,
      _isUsingMyLocation ? '1' : '0',
      sortedLangs.join(','),
    ].join('|');
  }

  void _resetAllFilters() {
    _filterDebounce?.cancel();
    _searchController.clear();
    _cityFilterController.clear();
    _pincodeFilterController.clear();
    setState(() {
      _searchQuery = '';
      _cityFilter = '';
      _pincodeFilter = '';
      _isUsingMyLocation = false;
      _selectedDateFilter = null;
      _selectedSlotFilter = 'Any Slot';
      _selectedSpecialty = 'All';
      _selectedLanguages.clear();
      _onlineOnlyFilter = false;
      _selectedConsultationMode = 'All';
      _backendFilteredDoctors = null;
      _backendFilteredClinics = null;
      _lastBackendQueryKey = '';
      _isSearchingBackend = false;
      _filterError = null;
      _visibleCount = _pageSize;
      _filterRequestSeq++;
    });
  }

  static double? _computeHaversineKm(
    double? lat1,
    double? lng1,
    double? lat2,
    double? lng2,
  ) {
    if (lat1 == null || lng1 == null || lat2 == null || lng2 == null) return null;
    if (!lat1.isFinite || !lng1.isFinite || !lat2.isFinite || !lng2.isFinite) return null;
    const double r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return double.parse((r * c).toStringAsFixed(1));
  }

  double? _resolveDoctorDistanceKm(DoctorModel doc) {
    if (!_isUsingMyLocation) return null;
    if (doc.distanceKm != null && doc.distanceKm!.isFinite) {
      return double.parse(doc.distanceKm!.toStringAsFixed(1));
    }
    final patient = _patientService.currentPatient;
    return _computeHaversineKm(
      patient.latitude,
      patient.longitude,
      doc.latitude,
      doc.longitude,
    );
  }

  void _triggerBackendFilterFetch({bool debounce = false}) {
    _filterDebounce?.cancel();
    final int scheduledSeq = ++_filterRequestSeq;
    if (!_hasActiveBackendFilters || (!widget.isAdminView && _doctorTabFilter == 1)) {
      if (mounted) {
        setState(() {
          _backendFilteredDoctors = null;
          _backendFilteredClinics = null;
          _lastBackendQueryKey = '';
          _isSearchingBackend = false;
          _filterError = null;
        });
      } else {
        _backendFilteredDoctors = null;
        _backendFilteredClinics = null;
        _lastBackendQueryKey = '';
        _isSearchingBackend = false;
        _filterError = null;
      }
      return;
    }

    final bool queryKeyChanged = _lastBackendQueryKey != _currentBackendQueryKey;
    if (mounted) {
      setState(() {
        if (queryKeyChanged) {
          _backendFilteredDoctors = null;
          _backendFilteredClinics = null;
          _lastBackendQueryKey = '';
        }
        _isSearchingBackend = true;
        _filterError = null;
      });
    } else {
      if (queryKeyChanged) {
        _backendFilteredDoctors = null;
        _backendFilteredClinics = null;
        _lastBackendQueryKey = '';
      }
      _isSearchingBackend = true;
      _filterError = null;
    }

    if (debounce) {
      _filterDebounce = Timer(const Duration(milliseconds: 220), () {
        if (mounted && scheduledSeq == _filterRequestSeq) {
          _fetchFilteredDoctorsFromBackend(expectedSeq: scheduledSeq);
        }
      });
    } else {
      _fetchFilteredDoctorsFromBackend(expectedSeq: scheduledSeq);
    }
  }

  Future<void> _fetchFilteredDoctorsFromBackend({int? expectedSeq}) async {
    final seq = expectedSeq ?? ++_filterRequestSeq;
    final queryKeySnapshot = _currentBackendQueryKey;
    final specClean = _selectedSpecialty.trim();
    final effectiveSpec = (specClean.isEmpty ||
            specClean.toLowerCase() == 'all' ||
            specClean.toLowerCase() == 'all specialties')
        ? null
        : specClean;
    final patient = _patientService.currentPatient;
    final useCoords = _isUsingMyLocation &&
        patient.latitude != null &&
        patient.longitude != null;

    final bool shouldSearchClinics = !widget.isAdminView &&
        _doctorTabFilter == 0 &&
        (_searchQuery.trim().isNotEmpty ||
            _pincodeFilter.trim().isNotEmpty ||
            _cityFilter.trim().isNotEmpty);

    try {
      final results = await Future.wait<Map<String, dynamic>>([
        _patientService.fetchDoctorsFilteredWithResult(
          city: _cityFilter.trim().isNotEmpty ? _cityFilter.trim() : null,
          pincode: _pincodeFilter.trim().isNotEmpty ? _pincodeFilter.trim() : null,
          specialty: effectiveSpec,
          availability: _onlineOnlyFilter ? 'Online' : null,
          consultationMode: _selectedConsultationMode != 'All' ? _selectedConsultationMode : null,
          date: _formattedSelectedDateYmd,
          timeSlot: _selectedSlotFilter != 'Any Slot' ? _selectedSlotFilter : null,
          languages: _selectedLanguages.isNotEmpty ? _selectedLanguages.toList() : null,
          search: _searchQuery.trim().isNotEmpty ? _searchQuery.trim() : null,
          patientLat: useCoords ? patient.latitude : null,
          patientLng: useCoords ? patient.longitude : null,
          includeUnavailable: !_onlineOnlyFilter,
        ),
        if (shouldSearchClinics)
          ApiService().fetchClinicsFilteredWithResult(
            search: _searchQuery.trim().isNotEmpty ? _searchQuery.trim() : null,
            city: _cityFilter.trim().isNotEmpty ? _cityFilter.trim() : null,
            pincode: _pincodeFilter.trim().isNotEmpty ? _pincodeFilter.trim() : null,
          )
        else
          Future.value(const <String, dynamic>{
            'success': true,
            'isAuthoritative': true,
            'clinics': <dynamic>[],
          }),
      ]);
      final result = results[0];
      final clinicResult = results[1];
      if (!mounted || seq != _filterRequestSeq) return;
      if (!_hasActiveBackendFilters || (!widget.isAdminView && _doctorTabFilter == 1)) {
        setState(() {
          _backendFilteredDoctors = null;
          _backendFilteredClinics = null;
          _lastBackendQueryKey = '';
          _isSearchingBackend = false;
          _filterError = null;
        });
        return;
      }

      final remoteDocs = List<DoctorModel>.from((result['doctors'] as List?) ?? const <DoctorModel>[]);
      final availLangs = List<String>.from((result['availableLanguages'] as List?) ?? const <String>[]);
      final isSuccess = result['success'] == true;
      final isAuthoritative = result['isAuthoritative'] == true;

      final clinicSuccess = clinicResult['success'] == true;
      final rawClinics = (clinicResult['clinics'] as List?) ?? const <dynamic>[];
      final remoteClinics = shouldSearchClinics && clinicSuccess
          ? rawClinics
              .whereType<Map>()
              .map((m) => ClinicModel.fromJson(Map<String, dynamic>.from(m)))
              .toList()
          : null;

      if ((isSuccess && (isAuthoritative || remoteDocs.isNotEmpty)) ||
          (shouldSearchClinics && clinicSuccess && (remoteClinics?.isNotEmpty ?? false))) {
        setState(() {
          if (isSuccess && (isAuthoritative || remoteDocs.isNotEmpty)) {
            _backendFilteredDoctors = remoteDocs;
          }
          if (shouldSearchClinics && clinicSuccess) {
            _backendFilteredClinics = remoteClinics ?? const <ClinicModel>[];
          } else if (!shouldSearchClinics) {
            _backendFilteredClinics = null;
          }
          _lastBackendQueryKey = queryKeySnapshot;
          _isSearchingBackend = false;
          _filterError = null;
          if (availLangs.isNotEmpty) {
            _backendDoctorLanguages = availLangs;
          }
        });
      } else {
        final requiresAuthoritativeBackend =
            DoctorSearchHelper.normalizePhoneQuery(_searchQuery.trim()) != null ||
                _patientService.allDoctors.isEmpty;
        setState(() {
          _isSearchingBackend = false;
          // Preserve existing matching doctors/clinics ONLY when retrying/refreshing the same query;
          // clear stale results if the user switched to a different search query that failed.
          if (_lastBackendQueryKey != queryKeySnapshot) {
            _backendFilteredDoctors = null;
            _backendFilteredClinics = null;
          }
          _filterError = (requiresAuthoritativeBackend &&
                  (_backendFilteredDoctors == null || _backendFilteredDoctors!.isEmpty) &&
                  (_backendFilteredClinics == null || _backendFilteredClinics!.isEmpty))
              ? (result['message']?.toString() ?? 'Unable to reach search service right now.')
              : null;
        });
      }
    } catch (_) {
      if (!mounted || seq != _filterRequestSeq) return;
      final requiresAuthoritativeBackend =
          DoctorSearchHelper.normalizePhoneQuery(_searchQuery.trim()) != null ||
              _patientService.allDoctors.isEmpty;
      setState(() {
        _isSearchingBackend = false;
        if (_lastBackendQueryKey != queryKeySnapshot) {
          _backendFilteredDoctors = null;
          _backendFilteredClinics = null;
        }
        _filterError = (requiresAuthoritativeBackend &&
                (_backendFilteredDoctors == null || _backendFilteredDoctors!.isEmpty) &&
                (_backendFilteredClinics == null || _backendFilteredClinics!.isEmpty))
            ? 'Unable to reach search service right now.'
            : null;
      });
    }
  }

  Future<void> _refreshDoctorsIfNeeded() async {
    if (mounted) {
      setState(() {
        _isSyncing = true;
        _syncError = null;
      });
    }
    try {
      final api = ApiService();
      await Future.wait([
        _patientService.syncDoctorsFromApi(includeUnavailable: true),
        _patientService.syncClinicsFromApi(),
      ]);
      if (_patientService.isCurrentSessionDoctor) {
        await _patientService.syncDoctorFavouriteDoctorsFromApi();
      } else {
        await _patientService.syncMyDoctorsFromApi();
      }
      final fetchedLangs = await api.fetchAvailableDoctorLanguages(
        includeUnavailable: true,
      );
      final resolvedLangs = fetchedLangs.isNotEmpty
          ? fetchedLangs
          : api.lastAvailableDoctorLanguages;
      if (mounted && resolvedLangs.isNotEmpty) {
        setState(() {
          _backendDoctorLanguages = resolvedLangs;
        });
      }
      if (_hasActiveBackendFilters && (widget.isAdminView || _doctorTabFilter == 0)) {
        // Never wipe already-matched search results during a background sync completion.
        // Only re-fetch if results haven't loaded for the current query/filter state or had an error.
        if (_backendFilteredDoctors == null ||
            _lastBackendQueryKey != _currentBackendQueryKey ||
            _filterError != null) {
          await _fetchFilteredDoctorsFromBackend(expectedSeq: _filterRequestSeq);
        }
      } else {
        _backendFilteredDoctors = null;
        _backendFilteredClinics = null;
        _lastBackendQueryKey = '';
      }
    } catch (e) {
      if (mounted) {
        _syncError = e.toString().replaceFirst('Exception: ', '');
      }
    }
    if (mounted) {
      setState(() => _isSyncing = false);
    }
  }

  void _openDoctorDetails(DoctorModel doc) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (profileContext) => DoctorProfileScreen(
          doctor: doc,
          isAdminView: widget.isAdminView,
          onAdminEditDoctor: widget.onAdminEditDoctor != null
              ? () => widget.onAdminEditDoctor!(profileContext, doc)
              : null,
          onAdminDeleteDoctor: widget.onAdminDeleteDoctor != null
              ? () => widget.onAdminDeleteDoctor!(profileContext, doc)
              : null,
          onAdminAssignDoctor: widget.onAdminAssignDoctor != null
              ? () => widget.onAdminAssignDoctor!(profileContext, doc)
              : null,
        ),
      ),
    );
  }

  bool _matchesSpecialty(DoctorModel d, String selectedSpec) {
    final clean = selectedSpec.trim();
    if (clean.isEmpty || clean.toLowerCase() == 'all' || clean.toLowerCase() == 'all specialties') {
      return true;
    }
    return MedicalSpecialtyModel.matchesSpecialtyFilter(
      d.specialty,
      clean,
      specialties: _patientService.specialties,
    );
  }

  bool _isLanguageSelected(String lang) {
    final targetKey = ApiService.canonicalLanguageKey(lang);
    if (targetKey.isEmpty) return false;
    return _selectedLanguages.any((s) => ApiService.canonicalLanguageKey(s) == targetKey);
  }

  void _toggleLanguageSelection(String lang) {
    final clean = ApiService.canonicalLanguageDisplayName(lang);
    final targetKey = ApiService.canonicalLanguageKey(lang);
    if (ApiService.isAnyLanguageToken(targetKey)) {
      setState(() {
        _selectedLanguages.clear();
        _visibleCount = _pageSize;
      });
      _triggerBackendFilterFetch();
      return;
    }
    setState(() {
      final existing = _selectedLanguages
          .where((s) => ApiService.canonicalLanguageKey(s) == targetKey)
          .toList();
      if (existing.isNotEmpty) {
        _selectedLanguages.removeAll(existing);
      } else {
        _selectedLanguages.add(clean.isNotEmpty ? clean : lang.trim());
      }
      _visibleCount = _pageSize;
    });
    _triggerBackendFilterFetch();
  }

  void _clearLanguageFilter() {
    setState(() {
      _selectedLanguages.clear();
      _visibleCount = _pageSize;
    });
    _triggerBackendFilterFetch();
  }

  bool _matchesLanguage(DoctorModel d) {
    return ApiService.doctorLanguagesMatch(d.languages, _selectedLanguages);
  }

  void _toggleUseMyLocation() {
    setState(() {
      _isUsingMyLocation = !_isUsingMyLocation;
      _visibleCount = _pageSize;
      final patient = _patientService.currentPatient;
      final hasCoords = patient.latitude != null && patient.longitude != null;
      if (_isUsingMyLocation) {
        // When patient has coordinates, sort doctors across India by true Haversine distance
        // without restricting to a single pincode. Otherwise, fall back to saved city (or pincode if city is empty).
        if (!hasCoords) {
          if (patient.city.trim().isNotEmpty && _cityFilter.trim().isEmpty) {
            _cityFilter = patient.city.trim();
            _cityFilterController.text = _cityFilter;
          } else if (patient.city.trim().isEmpty &&
              patient.pincode.trim().isNotEmpty &&
              _pincodeFilter.trim().isEmpty) {
            _pincodeFilter = patient.pincode.trim();
            _pincodeFilterController.text = _pincodeFilter;
          }
        }
      } else {
        if (patient.city.trim().isNotEmpty &&
            _cityFilter.trim().toLowerCase() == patient.city.trim().toLowerCase()) {
          _cityFilter = '';
          _cityFilterController.clear();
        }
        if (patient.pincode.trim().isNotEmpty &&
            _pincodeFilter.trim().toLowerCase() == patient.pincode.trim().toLowerCase()) {
          _pincodeFilter = '';
          _pincodeFilterController.clear();
        }
      }
    });
    _triggerBackendFilterFetch();
  }

  void _handleSelectSpecialtyFromDropdown(String specialty) {
    final clean = specialty.trim();
    if (clean.isEmpty || clean.toLowerCase() == 'all' || clean.toLowerCase() == 'all specialties') {
      if (widget.isSpecialtyPage && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
        return;
      }
      setState(() => _selectedSpecialty = 'All');
      _triggerBackendFilterFetch();
      return;
    }

    if (widget.isSpecialtyPage && _selectedSpecialty.toLowerCase() == clean.toLowerCase()) {
      return;
    }

    // Navigate to a separate page for the selected specialty
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FindDoctorsScreen(
          initialSpecialty: clean,
          initialLanguage: _selectedLanguages.isEmpty ? 'Any language' : _selectedLanguages.join(','),
          isSpecialtyPage: true,
          isAdminView: widget.isAdminView,
          onAdminEditDoctor: widget.onAdminEditDoctor,
          onAdminDeleteDoctor: widget.onAdminDeleteDoctor,
          onAdminAssignDoctor: widget.onAdminAssignDoctor,
          onAdminCreateDoctor: widget.onAdminCreateDoctor,
        ),
      ),
    );
  }

  bool _matchesDateAndSlotFilter(DoctorModel d) {
    if (_selectedDateFilter != null) {
      final ymd =
          '${_selectedDateFilter!.year.toString().padLeft(4, '0')}-${_selectedDateFilter!.month.toString().padLeft(2, '0')}-${_selectedDateFilter!.day.toString().padLeft(2, '0')}';
      final cachedAvail = _patientService.getCachedAvailability(d.id, ymd);
      if (cachedAvail != null) {
        if (cachedAvail.isBlocked || cachedAvail.availableSlots.isEmpty) {
          return false;
        }
        if (_selectedSlotFilter != 'Any Slot') {
          final targetSlot = _selectedSlotFilter.trim().toLowerCase();
          final hasSlotInDate = cachedAvail.availableSlots.any((s) => s.trim().toLowerCase() == targetSlot);
          if (!hasSlotInDate) return false;
        }
      } else {
        final blockedList = _patientService.getCachedBlockedDates(d.id);
        if (blockedList.any((b) => b.isBlocked && b.date.split('T').first == ymd)) {
          return false;
        }
      }
    }
    if (_selectedSlotFilter != 'Any Slot') {
      final targetSlot = _selectedSlotFilter.trim().toLowerCase();
      if (d.nextAvailableSlots.isNotEmpty) {
        final hasMatchingSlot = d.nextAvailableSlots.any((s) => s.trim().toLowerCase() == targetSlot);
        if (!hasMatchingSlot) return false;
      }
    }
    return true;
  }

  List<String> get _availableSlotFilterOptions {
    final slots = <String>{
      '09:00 AM',
      '10:00 AM',
      '10:30 AM',
      '11:00 AM',
      '02:00 PM',
      '04:00 PM',
      '05:00 PM',
    };
    for (final d in _patientService.allDoctors) {
      for (final s in d.nextAvailableSlots) {
        if (s.trim().isNotEmpty) slots.add(s.trim());
      }
    }
    return <String>['Any Slot', ...slots];
  }

  void _selectConsultationMode(String mode) {
    final normalized = _normalizeConsultationModeSelection(mode);
    setState(() {
      _selectedConsultationMode = normalized;
      if (normalized == 'Online') {
        _onlineOnlyFilter = true;
      } else if (normalized == 'Offline') {
        _onlineOnlyFilter = false;
      }
      _visibleCount = _pageSize;
    });
    _triggerBackendFilterFetch();
  }

  String _tr(String key, String adminFallback) =>
      widget.isAdminView ? adminFallback : PatientLocaleService().t(key);

  @override
  Widget build(BuildContext context) {
    if (!widget.isAdminView) {
      return PatientLocaleScope(
        child: Builder(
          builder: (ctx) => _buildScaffold(ctx),
        ),
      );
    }
    return _buildScaffold(context);
  }

  List<DoctorModel> _dedupeAndFilterEligible(List<DoctorModel> docs) {
    final seen = <String>{};
    final out = <DoctorModel>[];
    for (final d in docs) {
      if (!widget.isAdminView && !d.isPubliclyEligible) continue;
      final key = d.id.trim().isNotEmpty
          ? d.id.trim()
          : (d.userId.trim().isNotEmpty ? d.userId.trim() : d.name.trim().toLowerCase());
      if (key.isNotEmpty && !seen.add(key)) continue;
      out.add(d);
    }
    return out;
  }

  /// Authoritative ID-first doctor-clinic association check (supports multi-clinic `associatedClinics`
  /// and excludes removed/inactive associations). Falls back to clinic name only when doctor `clinicId` is empty.
  bool _isDoctorAssociatedWithClinic(DoctorModel d, ClinicModel c) {
    final cid = c.id.trim();
    final cuid = c.userId.trim();
    final cname = c.clinicName.trim().toLowerCase();

    if (cid.isNotEmpty && d.clinicId.trim() == cid) return true;
    if (cuid.isNotEmpty && d.clinicId.trim() == cuid) return true;

    for (final assoc in d.associatedClinics) {
      final status = (assoc['status'] ?? '').toString().trim().toUpperCase();
      if (status == 'REMOVED' || status == 'INACTIVE') continue;
      final aCid = (assoc['clinicId'] ?? assoc['clinic_id'] ?? '').toString().trim();
      if (cid.isNotEmpty && aCid == cid) return true;
      if (cuid.isNotEmpty && aCid == cuid) return true;
      if (cid.isEmpty && cname.isNotEmpty) {
        final aName = (assoc['clinicName'] ?? assoc['clinic_name'] ?? '').toString().trim().toLowerCase();
        if (aName == cname) return true;
      }
    }

    if (d.clinicId.trim().isEmpty && cname.isNotEmpty && d.clinicName.trim().toLowerCase() == cname) {
      return true;
    }
    return false;
  }

  bool _matchesSecondaryFilters(DoctorModel d) {
    if (_selectedConsultationMode == 'Online') {
      // Strictly display ONLY doctors who have online consultation enabled AND are available
      if (!d.onlineConsultationEnabled || !d.isAvailable) return false;
    } else if (_selectedConsultationMode == 'Offline') {
      // Strictly display ONLY doctors who provide in-person consultations AND are available (exclude Online-Only doctors)
      if (!d.inPersonConsultationEnabled || !d.isAvailable) return false;
    } else if (_onlineOnlyFilter && !d.isOnline) {
      return false;
    }
    if (!_matchesSpecialty(d, _selectedSpecialty)) return false;
    if (!_matchesLanguage(d)) return false;
    if (!_matchesDateAndSlotFilter(d)) return false;
    return true;
  }

  bool _matchesDirectClinicQuery(ClinicModel c) {
    final trimmedQ = _searchQuery.trim();
    final cityQ = _cityFilter.trim().toLowerCase();
    final pinQ = _pincodeFilter.trim().toLowerCase();
    if (trimmedQ.isNotEmpty &&
        !DoctorSearchHelper.matchesClinicModel(
          c,
          trimmedQ,
          associatedDoctors: const [],
        )) {
      return false;
    }
    if (cityQ.isNotEmpty &&
        !c.city.toLowerCase().contains(cityQ) &&
        !c.location.toLowerCase().contains(cityQ) &&
        !c.clinicAddress.toLowerCase().contains(cityQ)) {
      return false;
    }
    if (pinQ.isNotEmpty &&
        !c.pincode.toLowerCase().contains(pinQ) &&
        !c.location.toLowerCase().contains(pinQ) &&
        !c.clinicAddress.toLowerCase().contains(pinQ)) {
      return false;
    }
    return trimmedQ.isNotEmpty || cityQ.isNotEmpty || pinQ.isNotEmpty;
  }

  void _clearSecondaryFiltersKeepSearch() {
    setState(() {
      _selectedConsultationMode = 'All';
      _onlineOnlyFilter = false;
      _selectedLanguages.clear();
      _selectedSpecialty = 'All';
      _selectedDateFilter = null;
      _selectedSlotFilter = 'Any Slot';
      _visibleCount = _pageSize;
    });
    _triggerBackendFilterFetch();
  }

  bool get _hasActiveSecondaryFilter =>
      _selectedConsultationMode != 'All' ||
      _onlineOnlyFilter ||
      _selectedLanguages.isNotEmpty ||
      (_selectedSpecialty.trim().isNotEmpty &&
          _selectedSpecialty.trim().toLowerCase() != 'all' &&
          _selectedSpecialty.trim().toLowerCase() != 'all specialties') ||
      _selectedDateFilter != null ||
      _selectedSlotFilter != 'Any Slot';

  Widget _buildScaffold(BuildContext context) {
    final allDocs = _dedupeAndFilterEligible(_patientService.allDoctors);
    final myDocs = _dedupeAndFilterEligible(
      _patientService.isCurrentSessionDoctor
          ? _patientService.doctorFavouriteDoctors
          : _patientService.myDoctors,
    );
    final isFavTab = !widget.isAdminView && _doctorTabFilter == 1;
    final bool backendKeyMatches = _lastBackendQueryKey == _currentBackendQueryKey;
    final useBackendFiltered = !isFavTab &&
        _hasActiveBackendFilters &&
        backendKeyMatches &&
        _backendFilteredDoctors != null;
    final List<ClinicModel>? keyMatchedBackendClinics =
        backendKeyMatches ? _backendFilteredClinics : null;
    final baseDocs = isFavTab
        ? myDocs
        : (useBackendFiltered ? _dedupeAndFilterEligible(_backendFilteredDoctors!) : allDocs);

    // Build deduplicated pool of known clinics (local + strictly query-key-matched backend clinics)
    final List<ClinicModel> candidateClinics = () {
      final seenClinicKeys = <String>{};
      final out = <ClinicModel>[];
      void addClinic(ClinicModel c) {
        final cid = c.id.trim();
        final cuid = c.userId.trim();
        final cname = c.clinicName.trim().toLowerCase();
        final primaryKey = cid.isNotEmpty
            ? 'id:$cid'
            : (cuid.isNotEmpty ? 'uid:$cuid' : 'name:$cname');
        if (primaryKey == 'name:' || seenClinicKeys.contains(primaryKey)) return;
        if (cuid.isNotEmpty && seenClinicKeys.contains('uid:$cuid')) return;
        seenClinicKeys.add(primaryKey);
        if (cuid.isNotEmpty) seenClinicKeys.add('uid:$cuid');
        out.add(c);
      }

      for (final c in _patientService.allClinics) {
        addClinic(c);
      }
      if (keyMatchedBackendClinics != null) {
        for (final c in keyMatchedBackendClinics) {
          addClinic(c);
        }
      }
      return out;
    }();

    // Matching clinics for active search / pincode / city queries (Patient All Doctors tab only)
    final bool hasClinicSearchInput = !widget.isAdminView &&
        !isFavTab &&
        (_searchQuery.trim().isNotEmpty ||
            _pincodeFilter.trim().isNotEmpty ||
            _cityFilter.trim().isNotEmpty);

    final String cityQ = _cityFilter.trim().toLowerCase();
    final String pinQ = _pincodeFilter.trim().toLowerCase();
    final DoctorSearchIntent searchIntent = DoctorSearchHelper.classifySearchIntent(
      _searchQuery,
      exactClinicNames: candidateClinics.map((c) => c.clinicName),
    );

    // Helper: strictly match city & pincode filters on a doctor (excluding REMOVED/INACTIVE associations).
    bool matchesCityAndPincode(DoctorModel d, List<ClinicModel> refClinics) {
      if (cityQ.isNotEmpty) {
        final ownCityMatch = d.city.toLowerCase().contains(cityQ) ||
            d.state.toLowerCase().contains(cityQ) ||
            d.clinicAddress.toLowerCase().contains(cityQ) ||
            d.clinicName.toLowerCase().contains(cityQ);
        final assocCityMatch = refClinics.any(
          (c) =>
              _isDoctorAssociatedWithClinic(d, c) &&
              (c.city.toLowerCase().contains(cityQ) ||
                  c.location.toLowerCase().contains(cityQ) ||
                  c.clinicAddress.toLowerCase().contains(cityQ)),
        );
        if (!ownCityMatch && !assocCityMatch) return false;
      }

      if (pinQ.isNotEmpty) {
        final ownPinMatch = d.pincode.toLowerCase().contains(pinQ) ||
            d.clinicAddress.toLowerCase().contains(pinQ) ||
            d.associatedClinics.any((a) {
              final status = (a['status'] ?? '').trim().toUpperCase();
              if (status == 'REMOVED' || status == 'INACTIVE') return false;
              return (a['pincode'] ?? '').toLowerCase().contains(pinQ) ||
                  (a['clinicAddress'] ?? '').toLowerCase().contains(pinQ);
            });
        final assocPinMatch = refClinics.any(
          (c) =>
              _isDoctorAssociatedWithClinic(d, c) &&
              (c.pincode.toLowerCase().contains(pinQ) ||
                  c.location.toLowerCase().contains(pinQ) ||
                  c.clinicAddress.toLowerCase().contains(pinQ)),
        );
        if (!ownPinMatch && !assocPinMatch) return false;
      }
      return true;
    }

    // Helper: match partial clinic name (fallback when plain-text search matches no doctor/specialty/location)
    bool matchesClinicNameFallback(ClinicModel c) {
      final trimmedQ = _searchQuery.trim();
      if (trimmedQ.isEmpty) return false;
      if (!DoctorSearchHelper.matchesClinicNameOnly(c, trimmedQ)) return false;
      if (cityQ.isNotEmpty &&
          !c.city.toLowerCase().contains(cityQ) &&
          !c.location.toLowerCase().contains(cityQ) &&
          !c.clinicAddress.toLowerCase().contains(cityQ)) {
        return false;
      }
      if (pinQ.isNotEmpty &&
          !c.pincode.toLowerCase().contains(pinQ) &&
          !c.location.toLowerCase().contains(pinQ) &&
          !c.clinicAddress.toLowerCase().contains(pinQ)) {
        return false;
      }
      return true;
    }

    // 1. Direct clinic matches when search intent permits clinic matching:
    //    - DoctorSearchIntent.none (dedicated city/pincode input only)
    //    - DoctorSearchIntent.phoneOrPincode (numeric phone/pincode search)
    //    - DoctorSearchIntent.clinic (explicit facility keyword like "Srinus Clinic" or exact full clinic name)
    //    For DoctorSearchIntent.plainText (e.g., "sri", "gls"), doctor name/specialty/location ALWAYS win first;
    //    partial clinic name is only used as fallback when no doctor name/specialty/location matches.
    final bool allowDirectClinicMatch =
        searchIntent == DoctorSearchIntent.none ||
        searchIntent == DoctorSearchIntent.phoneOrPincode ||
        searchIntent == DoctorSearchIntent.clinic;
    final List<ClinicModel> directClinicMatches = (hasClinicSearchInput && allowDirectClinicMatch)
        ? candidateClinics.where(_matchesDirectClinicQuery).toList()
        : const <ClinicModel>[];

    // Tracks fallback clinics matched by partial clinic name (e.g., "gls" -> "GLS DENTAL LASER & IMPLANT CENTRE")
    List<ClinicModel> fallbackClinicMatches = const <ClinicModel>[];

    // 2. Strictly matched doctors (before secondary filters like Online/Offline/Language):
    final List<DoctorModel> rawSearchMatchedDocs = () {
      if (!hasClinicSearchInput) {
        return baseDocs;
      }
      if (allowDirectClinicMatch && directClinicMatches.isNotEmpty) {
        final combined = <DoctorModel>[];
        for (final clinic in directClinicMatches) {
          combined.addAll(
            allDocs.where((d) => _isDoctorAssociatedWithClinic(d, clinic)),
          );
        }
        // Include any doctor returned by the query-key-matched backend who is genuinely
        // associated with a directly matched clinic (handles doctors outside initial local snapshot).
        if (useBackendFiltered) {
          combined.addAll(
            baseDocs.where(
              (d) => directClinicMatches.any((c) => _isDoctorAssociatedWithClinic(d, c)),
            ),
          );
        }
        return _dedupeAndFilterEligible(combined);
      }

      // If search intent was explicitly 'clinic' and zero clinics matched, return empty.
      if (searchIntent == DoctorSearchIntent.clinic) {
        return const <DoctorModel>[];
      }

      // Doctor-prefix, plain-text (e.g., "sri", "rag", "gls"), or solo-doctor phone/pincode search:
      // Apply deterministic intent filtering — doctor name/specialty/location take strict priority.
      final eligibleBase = _dedupeAndFilterEligible(baseDocs)
          .where((d) => matchesCityAndPincode(d, candidateClinics))
          .toList();
      final intentMatched = DoctorSearchHelper.filterDoctorsBySearchIntent(
        eligibleBase,
        _searchQuery,
        includePersonalPhone: widget.isAdminView,
        includeClinicNameFallback: false,
        knownClinics: candidateClinics,
      );
      if (intentMatched.isNotEmpty || searchIntent != DoctorSearchIntent.plainText) {
        return intentMatched;
      }

      // Fallback: plain-text query (e.g., "gls") matched no doctor name/specialty/location;
      // check candidateClinics first so Matching Clinics stays strictly scoped to matching clinics
      // (never unrelated clinics of multi-clinic doctors) and works even before Edge redeploy.
      fallbackClinicMatches = candidateClinics.where(matchesClinicNameFallback).toList();
      if (fallbackClinicMatches.isNotEmpty) {
        final combined = <DoctorModel>[];
        for (final clinic in fallbackClinicMatches) {
          combined.addAll(
            allDocs.where((d) => _isDoctorAssociatedWithClinic(d, clinic)),
          );
        }
        if (useBackendFiltered) {
          combined.addAll(
            baseDocs.where(
              (d) => fallbackClinicMatches.any((c) => _isDoctorAssociatedWithClinic(d, c)),
            ),
          );
        }
        return _dedupeAndFilterEligible(combined);
      }

      return eligibleBase
          .where((d) => DoctorSearchHelper.matchesDoctorClinicNameOnly(
                d,
                _searchQuery,
                knownClinics: candidateClinics,
              ))
          .toList();
    }();

    // 3. Matching clinics:
    //    - For clinic/pincode/phone/city searches: ONLY the directly matching clinics.
    //    - For plain-text fallback (e.g., "gls"): the matched clinics.
    //    - For doctor-prefix / plain-text doctor searches: ONLY active clinics genuinely associated
    //      with the strictly matching doctors (never unrelated clinics or REMOVED associations).
    final List<ClinicModel> matchingClinics = () {
      if (!hasClinicSearchInput) return const <ClinicModel>[];
      if (allowDirectClinicMatch && directClinicMatches.isNotEmpty) {
        return directClinicMatches;
      }
      if (fallbackClinicMatches.isNotEmpty) {
        return fallbackClinicMatches;
      }
      if (rawSearchMatchedDocs.isEmpty) {
        return const <ClinicModel>[];
      }
      return candidateClinics
          .where((c) => rawSearchMatchedDocs.any((d) => _isDoctorAssociatedWithClinic(d, c)))
          .toList();
    }();

    final filteredDocs = rawSearchMatchedDocs.where((d) {
      if (!_matchesSecondaryFilters(d)) return false;
      if (hasClinicSearchInput || useBackendFiltered) {
        return true;
      }
      if (_searchQuery.trim().isNotEmpty) {
        final ok = DoctorSearchHelper.filterDoctorsBySearchIntent(
          [d],
          _searchQuery,
          includePersonalPhone: widget.isAdminView || d.canViewPersonalPhone,
          knownClinics: candidateClinics,
        ).isNotEmpty;
        if (!ok) return false;
      }
      return matchesCityAndPincode(d, candidateClinics);
    }).toList();

    final bool hasDoctorsHiddenBySecondaryFilters = hasClinicSearchInput &&
        filteredDocs.isEmpty &&
        _hasActiveSecondaryFilter &&
        rawSearchMatchedDocs.isNotEmpty;

    if (_isUsingMyLocation) {
      filteredDocs.sort((a, b) {
        final da = _resolveDoctorDistanceKm(a);
        final db = _resolveDoctorDistanceKm(b);
        if (da == null && db == null) return 0;
        if (da == null) return 1;
        if (db == null) return -1;
        return da.compareTo(db);
      });
    }

    final visibleDocs = filteredDocs.length > _visibleCount
        ? filteredDocs.take(_visibleCount).toList()
        : filteredDocs;
    final hasMoreDocs = filteredDocs.length > visibleDocs.length;

    final isSpecificSpecialty =
        _selectedSpecialty.trim().isNotEmpty && _selectedSpecialty.trim().toLowerCase() != 'all';
    final pageTitle = (widget.isSpecialtyPage && isSpecificSpecialty)
        ? FindDoctorsScreen.formatSpecialtyTitle(_selectedSpecialty, isAdminView: widget.isAdminView, isSpecialtyPage: widget.isSpecialtyPage)
        : (widget.isAdminView ? 'Doctors Directory' : _tr('find_doctors', 'Find Doctors'));

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        leadingWidth: 110,
        leading: InkWell(
          key: const Key('back_to_patient_dashboard_button'),
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            if (widget.onBack != null) {
              widget.onBack!();
            } else if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: AppTheme.textDark),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _tr('back_btn', 'Back'),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textDark,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        title: Text(
          pageTitle,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppTheme.textDark,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (widget.isAdminView && widget.onAdminCreateDoctor != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: TextButton.icon(
                onPressed: widget.onAdminCreateDoctor,
                icon: const Icon(Icons.person_add_rounded, size: 16, color: AppTheme.gsNavy),
                label: const Text(
                  '+ Create Doctor',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                ),
              ),
            ),
          IconButton(
            tooltip: _tr('refresh_doctors', 'Refresh Doctors'),
            onPressed: _refreshDoctorsIfNeeded,
            icon: const Icon(Icons.refresh_rounded, color: AppTheme.gsNavy),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: Colors.grey.shade200),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 84),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_tr('verified_by_gs', 'Verified by GS HEALTH'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(_tr('find_a_doctor', 'Find a doctor'),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textDark,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildHeaderBanner(filteredDocs.length, isSpecificSpecialty),
                  const SizedBox(height: 14),
                  if (!widget.isAdminView) ...[
                    _buildConsultationModeSelectionRow(),
                    const SizedBox(height: 12),
                  ],
                  if (!widget.isAdminView && !widget.isSpecialtyPage) ...[
                    _buildTabSelector(allDocs.length, myDocs.length),
                    const SizedBox(height: 12),
                  ],
                  _buildSearchBar(),
                  const SizedBox(height: 10),
                  _buildUseMyLocationRow(),
                  const SizedBox(height: 10),
                  _buildLocationFiltersRow(),
                  const SizedBox(height: 10),
                  _buildDateAndSlotFilterRow(),
                  const SizedBox(height: 12),
                  _buildAllSpecialtyDropdownAndFilterRow(),
                  const SizedBox(height: 10),
                  _buildLanguageFilterRow(),
                  const SizedBox(height: 10),
                  _buildOnlineAvailabilityFilterRow(),
                  const SizedBox(height: 16),
                  if ((_isSyncing && allDocs.isEmpty) ||
                      (_isSearchingBackend &&
                          filteredDocs.isEmpty &&
                          matchingClinics.isEmpty &&
                          _backendFilteredDoctors == null &&
                          _backendFilteredClinics == null))
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_syncError != null && allDocs.isEmpty)
                    _buildErrorState(_syncError!)
                  else if (_filterError != null &&
                      filteredDocs.isEmpty &&
                      matchingClinics.isEmpty &&
                      !isFavTab)
                    _buildErrorState(_filterError!, onRetry: _triggerBackendFilterFetch)
                  else if (filteredDocs.isEmpty && matchingClinics.isEmpty)
                    _buildEmptyState()
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (matchingClinics.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Matching Clinics (${matchingClinics.length})',
                              key: const Key('find_doctors_matching_clinics_heading'),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                          ),
                          ...matchingClinics.map((clinic) {
                            final assocDocs = rawSearchMatchedDocs
                                .where((d) => _isDoctorAssociatedWithClinic(d, clinic))
                                .toList();
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _buildClinicSearchRow(clinic, assocDocs),
                            );
                          }),
                          const SizedBox(height: 6),
                        ],
                        if (hasClinicSearchInput)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Matching Doctors (${filteredDocs.length})',
                              key: const Key('find_doctors_matching_doctors_heading'),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                          ),
                        if (matchingClinics.isNotEmpty && visibleDocs.isEmpty)
                          Container(
                            key: const Key('find_doctors_matching_doctors_empty'),
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(
                                      Icons.info_outline_rounded,
                                      size: 18,
                                      color: AppTheme.gsNavy,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        hasDoctorsHiddenBySecondaryFilters
                                            ? 'No matching doctors fit your active filters (consultation mode, availability, or language).'
                                            : 'No matching doctors found for this search.',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (hasDoctorsHiddenBySecondaryFilters) ...[
                                  const SizedBox(height: 10),
                                  OutlinedButton.icon(
                                    key: const Key('find_doctors_show_all_matching_btn'),
                                    onPressed: _clearSecondaryFiltersKeepSearch,
                                    icon: const Icon(Icons.filter_alt_off_rounded, size: 15),
                                    label: const Text(
                                      'Show All Matching Doctors',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppTheme.gsNavy,
                                      side: const BorderSide(color: AppTheme.gsNavy),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ...visibleDocs.map(
                          (doc) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _buildDoctorRow(doc),
                          ),
                        ),
                        if (hasMoreDocs)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: OutlinedButton.icon(
                              key: const Key('find_doctors_load_more_button'),
                              onPressed: () {
                                setState(() {
                                  _visibleCount += _pageSize;
                                });
                              },
                              icon: const Icon(Icons.expand_more_rounded, size: 18),
                              label: Text(
                                'Load More Doctors (${filteredDocs.length - visibleDocs.length} remaining)',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.gsNavy,
                                side: const BorderSide(color: AppTheme.gsNavy),
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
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
      ),
      floatingActionButton: widget.isAdminView
          ? null
          : BookConsultationFab(
              selectedSpecialty: _selectedSpecialty,
              onPressed: () => BookVisitFlowDialog.show(
                context,
                initialSpecialtyFilter: isSpecificSpecialty ? _selectedSpecialty : null,
                initialConsultationMode: _selectedConsultationMode == 'Online'
                    ? 'Online'
                    : 'In-Person',
              ),
            ),
    );
  }

  Widget _buildClinicSearchRow(
    ClinicModel clinic,
    List<DoctorModel> associatedDoctors,
  ) {
    final locationLine = [
      if (clinic.clinicAddress.trim().isNotEmpty)
        clinic.clinicAddress.trim()
      else if (clinic.location.trim().isNotEmpty)
        clinic.location.trim(),
      if (clinic.city.trim().isNotEmpty &&
          !clinic.clinicAddress.toLowerCase().contains(clinic.city.trim().toLowerCase()) &&
          !clinic.location.toLowerCase().contains(clinic.city.trim().toLowerCase()))
        clinic.city.trim(),
      if (clinic.pincode.trim().isNotEmpty &&
          !clinic.clinicAddress.contains(clinic.pincode.trim()) &&
          !clinic.location.contains(clinic.pincode.trim()))
        clinic.pincode.trim(),
    ].join(' · ');

    final docCount = associatedDoctors.isNotEmpty
        ? associatedDoctors.length
        : clinic.associatedDoctorsCount;

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: Key('find_doctors_clinic_card_${clinic.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openClinicDetailsSheet(clinic, associatedDoctors),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDFA),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.local_hospital_rounded,
                  color: Color(0xFF0F766E),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            clinic.clinicName.trim().isNotEmpty
                                ? clinic.clinicName.trim()
                                : 'Registered Clinic',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textDark,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE0F2FE),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'Clinic',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0369A1),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (locationLine.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        locationLine,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF475569),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (clinic.phone.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Icon(Icons.phone_outlined,
                              size: 13.5, color: Color(0xFF64748B)),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              clinic.phone.trim(),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            associatedDoctors.isNotEmpty
                                ? 'Doctors ($docCount): ${associatedDoctors.map((d) => d.name).take(2).join(', ')}${associatedDoctors.length > 2 ? ' +${associatedDoctors.length - 2}' : ''}'
                                : 'Associated Doctors: $docCount',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.gsNavy,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'View & Book',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded,
                            size: 16, color: AppTheme.gsNavy),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openClinicDetailsSheet(
    ClinicModel clinic,
    List<DoctorModel> associatedDoctors,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PatientClinicProfileScreen(
          clinic: clinic,
          initialDoctors: associatedDoctors,
        ),
      ),
    );
  }

  Widget _buildConsultationModeSelectionRow() {
    final isOnline = _selectedConsultationMode == 'Online';
    final isOffline = _selectedConsultationMode == 'Offline';

    return Container(
      key: const Key('find_doctors_consultation_mode_section'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune_rounded, size: 16, color: AppTheme.gsNavy),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _tr('consultation_mode', 'Consultation Mode'),
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textDark,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isOnline || isOffline)
                InkWell(
                  key: const Key('find_doctors_mode_all_chip'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _selectConsultationMode('All'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(_tr('show_all_modes', 'Show All Modes'),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  key: const Key('find_doctors_mode_online_card'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _selectConsultationMode('Online'),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    decoration: BoxDecoration(
                      color: isOnline ? const Color(0xFF0284C7) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isOnline ? const Color(0xFF0284C7) : const Color(0xFFCBD5E1),
                        width: isOnline ? 1.5 : 1.1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.videocam_rounded,
                          size: 18,
                          color: isOnline ? Colors.white : const Color(0xFF0284C7),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_tr('online_consultation', 'Online Consultation'),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: isOnline ? Colors.white : AppTheme.textDark,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(_tr('video_audio_call', 'Video / Audio Call'),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: isOnline ? Colors.white.withValues(alpha: 0.9) : const Color(0xFF64748B),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  key: const Key('find_doctors_mode_offline_card'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _selectConsultationMode('Offline'),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    decoration: BoxDecoration(
                      color: isOffline ? const Color(0xFF059669) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isOffline ? const Color(0xFF059669) : const Color(0xFFCBD5E1),
                        width: isOffline ? 1.5 : 1.1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.local_hospital_rounded,
                          size: 18,
                          color: isOffline ? Colors.white : const Color(0xFF059669),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_tr('offline_consultation_visit_clinic', 'Offline Consultation (Visit Clinic)'),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: isOffline ? Colors.white : AppTheme.textDark,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(_tr('visit_clinic_in_person', 'Visit Clinic In-Person'),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: isOffline ? Colors.white.withValues(alpha: 0.9) : const Color(0xFF64748B),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDateAndSlotFilterRow() {
    final slotOptions = _availableSlotFilterOptions;
    final dateLabel = _selectedDateFilter == null
        ? 'Available Date: Any'
        : 'Date: ${_selectedDateFilter!.day.toString().padLeft(2, '0')}/${_selectedDateFilter!.month.toString().padLeft(2, '0')}/${_selectedDateFilter!.year}';

    return Row(
      children: [
        Expanded(
          child: InkWell(
            key: const Key('find_doctors_date_filter_button'),
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: _selectedDateFilter ?? now,
                firstDate: DateTime(now.year, now.month, now.day),
                lastDate: now.add(const Duration(days: 60)),
              );
              if (picked != null && mounted) {
                setState(() {
                  _selectedDateFilter = picked;
                  _visibleCount = _pageSize;
                });
                _triggerBackendFilterFetch();
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: _selectedDateFilter != null ? const Color(0xFFEFF6FF) : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _selectedDateFilter != null ? AppTheme.gsNavy : Colors.grey.shade200,
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.gsNavy),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      dateLabel,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: _selectedDateFilter != null ? FontWeight.w700 : FontWeight.w500,
                        color: _selectedDateFilter != null ? AppTheme.gsNavy : AppTheme.textDark,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_selectedDateFilter != null)
                    GestureDetector(
                      key: const Key('find_doctors_clear_date_filter_btn'),
                      onTap: () {
                        setState(() {
                          _selectedDateFilter = null;
                          _visibleCount = _pageSize;
                        });
                        _triggerBackendFilterFetch();
                      },
                      child: const Icon(Icons.close_rounded, size: 16, color: AppTheme.gsRed),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: _selectedSlotFilter != 'Any Slot' ? const Color(0xFFEFF6FF) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _selectedSlotFilter != 'Any Slot' ? AppTheme.gsNavy : Colors.grey.shade200,
              ),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                key: const Key('find_doctors_slot_filter_dropdown'),
                isExpanded: true,
                value: slotOptions.contains(_selectedSlotFilter) ? _selectedSlotFilter : 'Any Slot',
                icon: const Icon(Icons.access_time_rounded, size: 16, color: AppTheme.gsNavy),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textDark,
                ),
                items: slotOptions.map((slot) {
                  return DropdownMenuItem<String>(
                    value: slot,
                    child: Text(
                      slot == 'Any Slot' ? 'Time Slot: Any' : 'Slot: $slot',
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val == null) return;
                  setState(() {
                    _selectedSlotFilter = val;
                    _visibleCount = _pageSize;
                  });
                  _triggerBackendFilterFetch();
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeaderBanner(int count, bool isSpecificSpecialty) {
    final bannerTitle = isSpecificSpecialty
        ? FindDoctorsScreen.formatSpecialtyTitle(_selectedSpecialty, isAdminView: widget.isAdminView, isSpecialtyPage: true)
        : 'Discover Healthcare Specialists';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: _primaryGradient,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppTheme.gsNavy.withValues(alpha: 0.16),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.medical_services_rounded,
              color: Colors.white,
              size: 26,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bannerTitle,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  isSpecificSpecialty
                      ? '$count verified ${_selectedSpecialty.trim()} specialist${count == 1 ? "" : "s"} • Select a doctor to view complete profile & availability'
                      : (count > 0
                          ? '$count verified doctors across ${_patientService.activeSpecialties.length} medical specialties • Tap a doctor to view profile'
                          : 'Browse verified medical specialists and book appointments online'),
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabSelector(int allCount, int myCount) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              key: const Key('find_doctors_all_tab'),
              onTap: () {
                _resetAllFilters();
                setState(() => _doctorTabFilter = 0);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                decoration: BoxDecoration(
                  color: _doctorTabFilter == 0 ? AppTheme.gsNavy : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.people_alt_rounded,
                      size: 16,
                      color: _doctorTabFilter == 0 ? Colors.white : AppTheme.textMedium,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'All Doctors ($allCount)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: _doctorTabFilter == 0 ? Colors.white : AppTheme.textMedium,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              key: const Key('find_doctors_favourites_tab'),
              onTap: () => setState(() {
                _doctorTabFilter = 1;
                _visibleCount = _pageSize;
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                decoration: BoxDecoration(
                  color: _doctorTabFilter == 1 ? AppTheme.gsNavy : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.favorite_rounded,
                      size: 16,
                      color: _doctorTabFilter == 1 ? AppTheme.gsRed : AppTheme.textMedium,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'My Favourite Doctors ($myCount)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: _doctorTabFilter == 1 ? Colors.white : AppTheme.textMedium,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: TextField(
        key: const ValueKey('find_doctors_search_input'),
        controller: _searchController,
        onChanged: (v) {
          setState(() {
            _searchQuery = v;
            _visibleCount = _pageSize;
          });
          _triggerBackendFilterFetch(debounce: true);
        },
        decoration: InputDecoration(
          hintText: _tr('search_doctor_hint', 'Name, speciality, city, clinic, address or pincode...'),
          hintStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 13.5),
          prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.gsNavy, size: 20),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                      _visibleCount = _pageSize;
                    });
                    _triggerBackendFilterFetch();
                  },
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        ),
      ),
    );
  }

  Widget _buildUseMyLocationRow() {
    return Row(
      children: [
        InkWell(
          key: const Key('use_my_location_button'),
          onTap: _toggleUseMyLocation,
          borderRadius: BorderRadius.circular(24),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: _isUsingMyLocation ? AppTheme.gsNavy : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: _isUsingMyLocation ? AppTheme.gsNavy : const Color(0xFFCBD5E1),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.my_location_rounded,
                  size: 16,
                  color: _isUsingMyLocation ? Colors.white : AppTheme.gsNavy,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(_tr('use_my_location', 'Use my location'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _isUsingMyLocation ? Colors.white : AppTheme.textDark,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(_tr('location_nearby_hint', 'Only used to find nearby doctors'),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Color(0xFF64748B),
              height: 1.25,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildLocationFiltersRow() {
    return Row(
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: TextField(
              key: const Key('filter_city_input'),
              controller: _cityFilterController,
              onChanged: (v) {
                setState(() {
                  _cityFilter = v;
                  _visibleCount = _pageSize;
                });
                _triggerBackendFilterFetch(debounce: true);
              },
              decoration: InputDecoration(
                hintText: _tr('filter_by_city', 'Filter by City...'),
                hintStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 12.5),
                prefixIcon: const Icon(Icons.location_city_rounded, color: AppTheme.gsNavy, size: 18),
                suffixIcon: _cityFilter.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 16),
                        onPressed: () {
                          _cityFilterController.clear();
                          setState(() {
                            _cityFilter = '';
                            _visibleCount = _pageSize;
                          });
                          _triggerBackendFilterFetch();
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: TextField(
              key: const Key('filter_pincode_input'),
              controller: _pincodeFilterController,
              onChanged: (v) {
                setState(() {
                  _pincodeFilter = v;
                  _visibleCount = _pageSize;
                });
                _triggerBackendFilterFetch(debounce: true);
              },
              decoration: InputDecoration(
                hintText: _tr('filter_by_pincode', 'Filter by Pincode...'),
                hintStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 12.5),
                prefixIcon: const Icon(Icons.pin_drop_outlined, color: AppTheme.gsNavy, size: 18),
                suffixIcon: _pincodeFilter.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 16),
                        onPressed: () {
                          _pincodeFilterController.clear();
                          setState(() {
                            _pincodeFilter = '';
                            _visibleCount = _pageSize;
                          });
                          _triggerBackendFilterFetch();
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAllSpecialtyDropdownAndFilterRow() {
    final options = _availableSpecialtyOptions;
    final isAllSelected = _selectedSpecialty.trim().isEmpty || _selectedSpecialty.trim().toLowerCase() == 'all';

    return Row(
      children: [
        // ALL Button — Medical Specialty Dropdown (preserves existing key & dropdown menu behavior)
        PopupMenuButton<String>(
          key: const Key('all_specialties_dropdown_button'),
          tooltip: _tr('select_medical_specialty', 'Select Medical Specialty'),
          position: PopupMenuPosition.under,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          color: Colors.white,
          onSelected: _handleSelectSpecialtyFromDropdown,
          itemBuilder: (context) {
            return options.map((spec) {
              final isItemAll = spec.toLowerCase() == 'all';
              final displayLabel = isItemAll ? 'All Specialties' : spec;
              final isCurrent = _selectedSpecialty.toLowerCase() == spec.toLowerCase();
              return PopupMenuItem<String>(
                key: Key('specialty_dropdown_item_$spec'),
                value: spec,
                child: Row(
                  children: [
                    Icon(
                      isCurrent ? Icons.check_circle_rounded : Icons.medical_services_outlined,
                      size: 16,
                      color: isCurrent ? AppTheme.gsNavy : AppTheme.textMedium,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        displayLabel,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600,
                          color: isCurrent ? AppTheme.gsNavy : AppTheme.textDark,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            }).toList();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.tune_rounded, size: 15, color: AppTheme.gsNavy),
                SizedBox(width: 4),
                Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: AppTheme.gsNavy),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        // Horizontally Scrollable Specialty Pill Row (All, General Dentist, Orthodontist, ...)
        Expanded(
          child: SingleChildScrollView(
            key: const Key('specialty_filter_scroll_view'),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: options.map((s) {
                final isChipAll = s.toLowerCase() == 'all';
                final isSelected = isChipAll
                    ? isAllSelected
                    : _selectedSpecialty.trim().toLowerCase() == s.trim().toLowerCase();
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: Key('specialty_chip_$s'),
                      borderRadius: BorderRadius.circular(24),
                      onTap: () {
                        setState(() {
                          _selectedSpecialty = isChipAll ? 'All' : s;
                          _visibleCount = _pageSize;
                        });
                        _triggerBackendFilterFetch();
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                        decoration: BoxDecoration(
                          color: isSelected ? AppTheme.gsNavy : Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: isSelected ? AppTheme.gsNavy : const Color(0xFFCBD5E1),
                            width: 1.1,
                          ),
                        ),
                        child: Text(
                          s,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                            color: isSelected ? Colors.white : AppTheme.textDark,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showLanguageMultiSelectDialog() async {
    final availableLangs = _supportedAndDoctorLanguages;
    final Set<String> draftSelected = Set<String>.from(_selectedLanguages);
    final ScrollController listScrollController = ScrollController();
    _languageSearchController.clear();
    String langSearch = '';

    bool isDraftSelected(String lang) {
      final targetKey = ApiService.canonicalLanguageKey(lang);
      if (targetKey.isEmpty) return false;
      return draftSelected.any((s) => ApiService.canonicalLanguageKey(s) == targetKey);
    }

    void toggleDraftLanguage(String lang) {
      final clean = ApiService.canonicalLanguageDisplayName(lang);
      final targetKey = ApiService.canonicalLanguageKey(lang);
      if (ApiService.isAnyLanguageToken(targetKey)) {
        draftSelected.clear();
        return;
      }
      final existing = draftSelected
          .where((s) => ApiService.canonicalLanguageKey(s) == targetKey)
          .toList();
      if (existing.isNotEmpty) {
        draftSelected.removeAll(existing);
      } else {
        draftSelected.add(clean.isNotEmpty ? clean : lang.trim());
      }
    }

    try {
      final applied = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) {
          return StatefulBuilder(
            builder: (ctx, setModalState) {
              final q = langSearch.trim().toLowerCase();
              final matchingLangs = q.isEmpty
                  ? availableLangs
                  : availableLangs.where((l) => l.toLowerCase().contains(q)).toList();
              final media = MediaQuery.of(ctx);
              final screenSize = media.size;
              final availableHeight = (screenSize.height - media.viewInsets.bottom).clamp(220.0, 900.0);
              final dialogWidth = (screenSize.width - 56).clamp(230.0, 360.0);
              final listMaxHeight = (availableHeight * 0.38).clamp(120.0, 320.0);

              return AlertDialog(
                key: const Key('language_multiselect_dialog'),
                insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                title: Row(
                  children: [
                    const Icon(Icons.translate_rounded, color: AppTheme.gsNavy, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(_tr('filter_by_language', 'Filter by Language'),
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (draftSelected.isNotEmpty)
                      TextButton(
                        key: const Key('language_multiselect_clear_btn'),
                        onPressed: () {
                          setModalState(() => draftSelected.clear());
                        },
                        child: Text(_tr('clear', 'Clear'),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.gsRed),
                        ),
                      ),
                  ],
                ),
                content: SizedBox(
                  width: dialogWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(_tr('select_languages_helper', 'Select one or more languages. Shows doctors speaking at least one selected language.'),
                            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.35),
                          ),
                        ),
                      ),
                      TextField(
                        key: const Key('language_search_input'),
                        controller: _languageSearchController,
                        onChanged: (val) {
                          setModalState(() => langSearch = val);
                        },
                        decoration: InputDecoration(
                          hintText: _tr('search_languages_hint', 'Search languages...'),
                          hintStyle: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
                          prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.gsNavy),
                          suffixIcon: langSearch.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 16),
                                  onPressed: () {
                                    _languageSearchController.clear();
                                    setModalState(() => langSearch = '');
                                  },
                                )
                              : null,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                            borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.3),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: listMaxHeight),
                        child: Scrollbar(
                          controller: listScrollController,
                          thumbVisibility: matchingLangs.length > 5,
                          child: SingleChildScrollView(
                            controller: listScrollController,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (q.isEmpty || 'any language'.contains(q))
                                  CheckboxListTile(
                                    key: const Key('language_checkbox_Any language'),
                                    value: draftSelected.isEmpty,
                                    activeColor: AppTheme.gsNavy,
                                    contentPadding: EdgeInsets.zero,
                                    dense: true,
                                    controlAffinity: ListTileControlAffinity.leading,
                                    title: Text(
                                      'Any language',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: draftSelected.isEmpty ? FontWeight.w700 : FontWeight.w500,
                                        color: AppTheme.textDark,
                                      ),
                                    ),
                                    onChanged: (_) {
                                      setModalState(() => draftSelected.clear());
                                    },
                                  ),
                                if (matchingLangs.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    child: Text(_tr('no_matching_languages', 'No matching languages found.'),
                                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                                    ),
                                  )
                                else
                                  ...matchingLangs.map((lang) {
                                    final checked = isDraftSelected(lang);
                                    return CheckboxListTile(
                                      key: Key('language_checkbox_$lang'),
                                      value: checked,
                                      activeColor: AppTheme.gsNavy,
                                      contentPadding: EdgeInsets.zero,
                                      dense: true,
                                      controlAffinity: ListTileControlAffinity.leading,
                                      title: Text(
                                        lang,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: checked ? FontWeight.w700 : FontWeight.w500,
                                          color: AppTheme.textDark,
                                        ),
                                      ),
                                      onChanged: (_) {
                                        setModalState(() => toggleDraftLanguage(lang));
                                      },
                                    );
                                  }),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  ElevatedButton(
                    key: const Key('language_multiselect_done_btn'),
                    onPressed: () => Navigator.of(dialogCtx).pop(true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: Text(_tr('done', 'Done'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              );
            },
          );
        },
      );

      if (applied == true && mounted) {
        setState(() {
          _selectedLanguages
            ..clear()
            ..addAll(draftSelected);
          _visibleCount = _pageSize;
        });
        _triggerBackendFilterFetch();
      }
    } finally {
      listScrollController.dispose();
    }
  }

  Widget _buildLanguageFilterRow() {
    final languages = _availableLanguageOptions;
    final isAnySelected = _selectedLanguages.isEmpty;
    final dropdownSummary = _selectedLanguages.isEmpty
        ? 'Filter by Language'
        : (_selectedLanguages.length <= 2
            ? _selectedLanguages.join(', ')
            : '${_selectedLanguages.length} Languages');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // Multi-Select Searchable "Filter by Language" Dropdown Button (no cramped fixed width)
            Flexible(
              child: InkWell(
                key: const Key('filter_by_language_dropdown'),
                onTap: _showLanguageMultiSelectDialog,
                borderRadius: BorderRadius.circular(24),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: _selectedLanguages.isNotEmpty ? const Color(0x14012A58) : Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: _selectedLanguages.isNotEmpty ? AppTheme.gsNavy : const Color(0xFFCBD5E1),
                      width: 1.1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.translate_rounded, size: 15, color: AppTheme.gsNavy),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          dropdownSummary,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: _selectedLanguages.isNotEmpty ? FontWeight.w700 : FontWeight.w600,
                            color: AppTheme.gsNavy,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: AppTheme.gsNavy),
                    ],
                  ),
                ),
              ),
            ),
            if (_selectedLanguages.isNotEmpty) ...[
              const SizedBox(width: 6),
              InkWell(
                key: const Key('clear_language_filter_button'),
                onTap: _clearLanguageFilter,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0x14FE3434),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0x40FE3434)),
                  ),
                  child: const Icon(Icons.close_rounded, size: 14, color: AppTheme.gsRed),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        // Full-Width Horizontally Scrollable Language Chips (displays all registered doctors' languages without clipping)
        SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            key: const Key('language_filter_scroll_view'),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: languages.map((lang) {
                final isAnyOption = lang.trim().toLowerCase() == 'any language';
                final isSelected = isAnyOption ? isAnySelected : _isLanguageSelected(lang);

                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: Key('language_filter_chip_$lang'),
                      borderRadius: BorderRadius.circular(24),
                      onTap: () => _toggleLanguageSelection(lang),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                        decoration: BoxDecoration(
                          color: isSelected ? AppTheme.gsNavy : Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: isSelected ? AppTheme.gsNavy : const Color(0xFFCBD5E1),
                            width: 1.1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!isAnyOption) ...[
                              Icon(
                                isSelected ? Icons.check_circle_rounded : Icons.translate_rounded,
                                size: 13.5,
                                color: isSelected ? Colors.white : AppTheme.gsNavy,
                              ),
                              const SizedBox(width: 5),
                            ],
                            Text(
                              lang,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                color: isSelected ? Colors.white : AppTheme.textDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOnlineAvailabilityFilterRow() {
    return Row(
      children: [
        Flexible(
          child: InkWell(
            key: const Key('online_availability_filter_chip'),
            borderRadius: BorderRadius.circular(24),
            onTap: () {
              setState(() {
                _onlineOnlyFilter = !_onlineOnlyFilter;
                _visibleCount = _pageSize;
              });
              _triggerBackendFilterFetch();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: _onlineOnlyFilter ? const Color(0xFF047857) : Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: _onlineOnlyFilter ? const Color(0xFF047857) : const Color(0xFFCBD5E1),
                  width: 1.1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _onlineOnlyFilter ? Colors.white : const Color(0xFF10B981),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _tr('available_online', 'Available Online'),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _onlineOnlyFilter ? Colors.white : AppTheme.textDark,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_hasAnyActiveFilter && (widget.isAdminView || _doctorTabFilter == 0)) ...[
          const SizedBox(width: 8),
          InkWell(
            key: const Key('find_doctors_clear_filters_btn'),
            borderRadius: BorderRadius.circular(24),
            onTap: _resetAllFilters,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFFFCA5A5), width: 1.1),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.filter_alt_off_rounded, size: 14, color: AppTheme.gsRed),
                  SizedBox(width: 4),
                  Text(
                    'Clear Filters',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.gsRed,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildEmptyState() {
    final isOnlineConsultationMode = _selectedConsultationMode == 'Online';
    final isOfflineConsultationMode = _selectedConsultationMode == 'Offline';
    final hasLanguageFilter = _doctorTabFilter != 1 && _selectedLanguages.isNotEmpty;
    final hasActiveFilters = _searchQuery.trim().isNotEmpty ||
        _cityFilter.trim().isNotEmpty ||
        _pincodeFilter.trim().isNotEmpty ||
        _onlineOnlyFilter ||
        isOnlineConsultationMode ||
        isOfflineConsultationMode ||
        _selectedDateFilter != null ||
        _selectedSlotFilter != 'Any Slot' ||
        (_selectedSpecialty.trim().isNotEmpty && _selectedSpecialty.trim().toLowerCase() != 'all') ||
        _selectedLanguages.isNotEmpty;

    final emptyTitle = _doctorTabFilter == 1
        ? 'No Favourite Doctors Yet'
        : isOnlineConsultationMode
            ? 'No doctors are currently available for online consultation in your selected location.'
            : isOfflineConsultationMode
                ? 'No doctors are currently available for offline clinic consultation in your selected location.'
                : (hasLanguageFilter
                    ? 'No doctors available for the selected language.'
                    : (hasActiveFilters ? 'No Matching Doctors Found' : 'Search to find a doctor'));

    final emptySubtitle = _doctorTabFilter == 1
        ? 'Switch to "All Doctors" and open a doctor profile to add your preferred specialists.'
        : isOnlineConsultationMode
            ? 'Only doctors with Online Consultation enabled are listed here. Try changing your location or switch to Offline Consultation (Visit Clinic).'
            : isOfflineConsultationMode
                ? 'Try clearing city/pincode or date/slot filters to view more clinic specialists.'
                : (hasLanguageFilter
                    ? 'No doctors currently match ${_selectedLanguages.join(', ')}. Choose another language or reset the language filter.'
                    : 'Type a name, speciality, city or pincode, or tap "Use my location" to see doctors near you.');

    return Container(
      key: const Key('find_doctors_empty_state'),
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppTheme.gsNavy.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              _doctorTabFilter == 1
                  ? Icons.favorite_border_rounded
                  : (hasLanguageFilter ? Icons.translate_rounded : Icons.search_rounded),
              size: 30,
              color: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            emptyTitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 17,
              color: AppTheme.textDark,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            emptySubtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppTheme.textMedium, fontSize: 13.5, height: 1.4),
          ),
          if (_doctorTabFilter == 1) ...[
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: () {
                _resetAllFilters();
                setState(() => _doctorTabFilter = 0);
              },
              icon: const Icon(Icons.people_alt_rounded, size: 16),
              label: Text(_tr('browse_all_doctors', 'Browse All Doctors')),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ] else if (hasLanguageFilter) ...[
            const SizedBox(height: 14),
            ElevatedButton.icon(
              key: const Key('empty_state_reset_language_filter_button'),
              onPressed: _clearLanguageFilter,
              icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
              label: Text(_tr('reset_language_filter', 'Reset Language Filter')),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ] else if (hasActiveFilters) ...[
            const SizedBox(height: 14),
            ElevatedButton.icon(
              key: const Key('empty_state_clear_all_filters_button'),
              onPressed: _resetAllFilters,
              icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
              label: const Text('Clear All Filters'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorState(String errorMessage, {VoidCallback? onRetry}) {
    return Container(
      key: const Key('find_doctors_error_state'),
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x40FE3434)),
      ),
      child: Column(
        children: [
          const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 36),
          const SizedBox(height: 10),
          Text(_tr('unable_to_load_doctors', 'Unable to load doctors'),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppTheme.textDark),
          ),
          const SizedBox(height: 4),
          Text(
            errorMessage,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, color: AppTheme.textMedium),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            key: const Key('find_doctors_retry_button'),
            onPressed: onRetry ?? _refreshDoctorsIfNeeded,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(_tr('retry', 'Retry')),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gsNavy,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  /// Doctor listing card showing name, photo, specialization, qualifications, experience,
  /// clinic/hospital, languages, online/available status, and next slot.
  Widget _buildDoctorRow(DoctorModel doc) {
    final cleanName = doc.name.replaceAll('Dr. ', '').replaceAll('Dr.', '').trim();
    final initial = cleanName.isNotEmpty ? cleanName[0].toUpperCase() : 'D';
    final displayName = doc.name.trim().toLowerCase().startsWith('dr')
        ? doc.name.trim()
        : 'Dr. ${doc.name.trim()}';
    final specialtyText = doc.specialty.trim().isNotEmpty ? doc.specialty.trim() : 'Medical Specialist';
    final qualText = doc.qualification.trim().isNotEmpty
        ? doc.qualification.trim()
        : MedicalSpecialtyModel.getDefaultQualificationForSpecialty(specialtyText);
    final clinicText = doc.clinicName.trim().isNotEmpty ? doc.clinicName.trim() : 'Independent Practice';
    final clinicAddrText = doc.clinicAddress.trim();
    final cityStatePinParts = <String>[
      if (doc.city.trim().isNotEmpty) doc.city.trim(),
      if (doc.state.trim().isNotEmpty) doc.state.trim(),
      if (doc.pincode.trim().isNotEmpty) doc.pincode.trim(),
    ];
    final locationSummary = cityStatePinParts.join(', ');
    final isDocAvailable = doc.isAvailable;
    final isDocOnline = doc.isOnline;
    final isDocBusy = doc.isBusy;
    final expText = doc.experienceYears > 0 ? '${doc.experienceYears} yrs exp' : '';
    final nextSlot = doc.nextAvailableSlots.isNotEmpty ? doc.nextAvailableSlots.first.trim() : '';
    final distanceKm = _resolveDoctorDistanceKm(doc);

    return Container(
      key: Key('doctor_card_${doc.id}'),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.025),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _openDoctorDetails(doc),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                // Circular Doctor Profile Image with live Online dot (Left)
                GestureDetector(
                  key: Key('doctor_image_${doc.id}'),
                  onTap: () => _openDoctorDetails(doc),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: !doc.hasProfileImage ? _primaryGradient : null,
                          color: doc.hasProfileImage ? AppTheme.gsNavy.withValues(alpha: 0.08) : null,
                        ),
                        alignment: Alignment.center,
                        child: ClipOval(
                          child: (doc.photoBytes != null && doc.photoBytes!.isNotEmpty)
                              ? Image.memory(
                                  doc.photoBytes!,
                                  key: Key('doctor_avatar_memory_${doc.id}'),
                                  width: 48,
                                  height: 48,
                                  fit: BoxFit.cover,
                                )
                              : (doc.profileImageUrl != null && doc.profileImageUrl!.trim().isNotEmpty)
                                  ? GsCachedNetworkImage(
                                      key: Key('doctor_avatar_network_${doc.id}'),
                                      imageUrl: doc.profileImageUrl!.trim(),
                                      width: 48,
                                      height: 48,
                                      fit: BoxFit.cover,
                                      errorWidget: Container(
                                        width: 48,
                                        height: 48,
                                        decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          gradient: _primaryGradient,
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          initial,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    )
                                  : Text(
                                      initial,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                        ),
                      ),
                      if (isDocOnline)
                        Positioned(
                          right: -1,
                          bottom: -1,
                          child: Container(
                            key: Key('doctor_online_dot_${doc.id}'),
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                // Doctor Details (Middle)
                Expanded(
                  child: GestureDetector(
                    key: Key('doctor_name_${doc.id}'),
                    onTap: () => _openDoctorDetails(doc),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                displayName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15.5,
                                  color: AppTheme.textDark,
                                ),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              flex: 0,
                              child: Container(
                                key: Key('doctor_availability_badge_${doc.id}'),
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: !isDocAvailable
                                      ? const Color(0xFFF1F5F9)
                                      : isDocBusy
                                          ? const Color(0xFFFEF3C7)
                                          : const Color(0x14012A58),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  !isDocAvailable
                                      ? 'Unavailable'
                                      : isDocBusy
                                          ? 'Busy'
                                          : (isDocOnline ? 'Online' : 'Available'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: !isDocAvailable
                                        ? const Color(0xFF64748B)
                                        : isDocBusy
                                            ? const Color(0xFFB45309)
                                            : const Color(0xFF012A58),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          expText.isNotEmpty
                              ? '$specialtyText • $qualText • $expText'
                              : '$specialtyText • $qualText',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryBlue,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                locationSummary.isNotEmpty ? '$clinicText • $locationSummary' : clinicText,
                                key: Key('doctor_clinic_location_${doc.id}'),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (distanceKm != null) ...[
                              const SizedBox(width: 6),
                              Container(
                                key: Key('doctor_distance_badge_${doc.id}'),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${distanceKm.toStringAsFixed(1)} km',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.gsNavy,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (clinicAddrText.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              const Icon(Icons.place_outlined, size: 12, color: Color(0xFF64748B)),
                              const SizedBox(width: 3),
                              Expanded(
                                child: Text(
                                  clinicAddrText,
                                  key: Key('doctor_address_${doc.id}'),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (doc.hasPhysicalClinicLocation) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                key: Key('doctor_location_status_${doc.id}'),
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: doc.hasCoordinates
                                      ? const Color(0xFFEFF6FF)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      doc.hasCoordinates ? Icons.location_on_rounded : Icons.map_outlined,
                                      size: 11,
                                      color: doc.hasCoordinates ? AppTheme.gsNavy : const Color(0xFF475569),
                                    ),
                                    const SizedBox(width: 3),
                                    Flexible(
                                      child: Text(
                                        doc.hasCoordinates ? 'Map Location Verified' : 'Clinic Address',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: doc.hasCoordinates ? AppTheme.gsNavy : const Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              InkWell(
                                key: Key('doctor_card_directions_${doc.id}'),
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => ClinicDirectionsHelper.launchDirections(
                                  context: context,
                                  latitude: doc.latitude,
                                  longitude: doc.longitude,
                                  mapsUrl: doc.resolvedMapsUrl,
                                  placeId: doc.placeId,
                                  clinicName: doc.clinicName,
                                  clinicAddress: doc.clinicAddress,
                                  city: doc.city,
                                  state: doc.state,
                                  pincode: doc.pincode,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    color: AppTheme.gsNavy.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.2)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.directions_rounded, size: 12, color: AppTheme.gsNavy),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(_tr('get_directions', 'Get Directions'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.gsNavy,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (doc.languages.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              const Icon(Icons.translate_rounded, size: 12, color: AppTheme.gsNavy),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  doc.languages.join(', '),
                                  key: Key('doctor_languages_${doc.id}'),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF475569),
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (nextSlot.isNotEmpty || (doc.reviewCount > 0 && doc.rating > 0)) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 3,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (nextSlot.isNotEmpty)
                                Text(
                                  'Next: $nextSlot',
                                  key: Key('doctor_next_slot_${doc.id}'),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF047857),
                                  ),
                                ),
                              if (doc.reviewCount > 0 && doc.rating > 0)
                                Text(
                                  '★ ${doc.rating.toStringAsFixed(1)} (${doc.reviewCount})',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFFB45309),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        // Consultation Mode Badges, Available Slots & Direct Booking Action Buttons
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 5,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (doc.onlineConsultationEnabled && doc.isAvailable)
                              Container(
                                key: Key('doctor_online_consultation_badge_${doc.id}'),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE0F2FE),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFF0284C7).withValues(alpha: 0.35)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.videocam_rounded, size: 12, color: Color(0xFF0284C7)),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(_tr('online_consultation_available', 'Online Consultation Available'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0369A1),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (doc.inPersonConsultationEnabled && doc.isAvailable && _selectedConsultationMode != 'Online')
                              Container(
                                key: Key('doctor_in_person_consultation_badge_${doc.id}'),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFECFDF5),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFF059669).withValues(alpha: 0.35)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.local_hospital_rounded, size: 12, color: Color(0xFF059669)),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(_tr('clinic_visit_available', 'Clinic Visit Available'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF047857),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            Container(
                              key: Key('doctor_available_slots_${doc.id}'),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: Text(
                                doc.nextAvailableSlots.isNotEmpty
                                    ? 'Slots: ${doc.nextAvailableSlots.take(3).join(', ')}'
                                    : (_selectedConsultationMode == 'Online'
                                        ? 'Slots: Online Slots Available'
                                        : 'Slots: Clinic Slots Available'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF334155),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                // Favourite Heart Toggle + Right-Arrow Indicator
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!widget.isAdminView &&
                        !(_patientService.isCurrentSessionDoctor && _patientService.isDoctorOwnProfile(doc)))
                      Builder(
                        builder: (context) {
                          final isDoctorSession = _patientService.isCurrentSessionDoctor;
                          final isFav = isDoctorSession
                              ? _patientService.isDoctorFavouriteSpecialist(doc)
                              : _patientService.isDoctorAdded(doc.id);
                          return IconButton(
                            key: Key('find_doctor_heart_btn_${doc.id}'),
                            tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                            onPressed: () async {
                              if (isDoctorSession) {
                                final ok = await _patientService.toggleDoctorFavouriteSpecialist(doc);
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      ok
                                          ? (isFav
                                              ? 'Removed ${doc.displayFullName} from My Favourite Doctors.'
                                              : 'Added ${doc.displayFullName} to My Favourite Doctors.')
                                          : (_patientService.lastDoctorFavouriteActionError ??
                                              'Could not update My Favourite Doctors. Please try again.'),
                                    ),
                                    backgroundColor: ok ? AppTheme.gsNavy : AppTheme.gsRed,
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              } else {
                                if (isFav) {
                                  await _patientService.removeDoctorFromMyDoctors(doc);
                                } else {
                                  await _patientService.addDoctorToMyDoctors(doc);
                                }
                              }
                            },
                            icon: Icon(
                              isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                              size: 20,
                              color: isFav ? AppTheme.gsRed : const Color(0xFF94A3B8),
                            ),
                          );
                        },
                      ),
                    InkWell(
                      key: Key('view_profile_button_${doc.id}'),
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => _openDoctorDetails(doc),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 16,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            // Full-width Action Row below doctor summary for clean mobile & desktop layout
            if (!widget.isAdminView && doc.isAvailable) ...[
              const SizedBox(height: 10),
              if (_doctorTabFilter == 1)
                Row(
                  key: Key('fav_tab_actions_row_${doc.id}'),
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        key: Key('fav_tab_book_visit_btn_${doc.id}'),
                        onPressed: () {
                          final mode = (!doc.inPersonConsultationEnabled && doc.onlineConsultationEnabled)
                              ? 'Online'
                              : 'In-Person';
                          BookVisitFlowDialog.show(
                            context,
                            preselectedDoctor: doc,
                            initialConsultationMode: mode,
                          );
                        },
                        icon: const Icon(Icons.calendar_month_rounded, size: 14),
                        label: Text(_tr('book_visit', 'Book Visit'),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.gsNavy,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: Key('fav_tab_refer_friend_btn_${doc.id}'),
                        onPressed: () => FavouriteDoctorReferDialog.show(
                          context,
                          favouriteDoctor: doc,
                          onReferralSubmitted: () => _patientService.syncReferralsFromApi(),
                        ),
                        icon: const Icon(Icons.person_add_alt_1_rounded, size: 14),
                        label: Text(
                          _tr('refer_a_friend', 'Refer a Friend'),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.gsNavy,
                          side: const BorderSide(color: AppTheme.gsNavy, width: 1.25),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (doc.onlineConsultationEnabled && _selectedConsultationMode != 'Offline')
                      ElevatedButton.icon(
                        key: Key('doctor_book_online_btn_${doc.id}'),
                        onPressed: () => BookVisitFlowDialog.show(
                          context,
                          preselectedDoctor: doc,
                          initialConsultationMode: 'Online',
                        ),
                        icon: const Icon(Icons.videocam_rounded, size: 14),
                        label: Text(
                          _tr('online_consultation', 'Book Online'),
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          minimumSize: const Size(0, 32),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    if (doc.inPersonConsultationEnabled && _selectedConsultationMode != 'Online')
                      ElevatedButton.icon(
                        key: Key('doctor_book_offline_btn_${doc.id}'),
                        onPressed: () => BookVisitFlowDialog.show(
                          context,
                          preselectedDoctor: doc,
                          initialConsultationMode: 'In-Person',
                        ),
                        icon: const Icon(Icons.calendar_month_rounded, size: 14),
                        label: Text(
                          _tr('book_appointment', 'Book Appointment'),
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.gsNavy,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          minimumSize: const Size(0, 32),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                  ],
                ),
            ],
          ],
        ),
      ),
        ),
      ),
    );
  }
}
