import 'package:flutter/material.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/doctor_search_helper.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../patient/presentation/screens/doctor_profile_screen.dart' as public_profile;

/// GS HEALTH – Doctor Dashboard: My Favourite Doctors Screen
///
/// Displays the authenticated doctor's Favourite Doctors and a Browse Doctors directory.
/// Supports search, multi-filter (specialization, city, clinic, consultation mode),
/// pull-to-refresh, pagination for large lists, and doctor-appropriate actions ONLY:
/// View Doctor Profile, Refer Patient, and Add/Remove Favourite (NO Book Appointment).
///
/// Strictly hides private personal contact numbers and excludes deleted/unapproved/inactive doctors
/// as well as the logged-in doctor's own profile.
class DoctorFavouriteDoctorsScreen extends StatefulWidget {
  final ValueChanged<DoctorModel>? onReferPatientToDoctor;
  final VoidCallback? onFindDoctors;

  const DoctorFavouriteDoctorsScreen({
    super.key,
    this.onReferPatientToDoctor,
    this.onFindDoctors,
  });

  @override
  State<DoctorFavouriteDoctorsScreen> createState() => _DoctorFavouriteDoctorsScreenState();
}

class _DoctorFavouriteDoctorsScreenState extends State<DoctorFavouriteDoctorsScreen> {
  final PatientProblemService _patientService = PatientProblemService();
  final TextEditingController _searchController = TextEditingController();

  int _activeTab = 0; // 0 = Favourite Doctors, 1 = Browse Doctors
  String _searchQuery = '';
  String _selectedSpecialty = 'All';
  String _selectedCity = 'All';
  String _selectedClinic = 'All';
  String _selectedConsultationMode = 'All'; // 'All' | 'Online' | 'In-Person'

  static const int _pageSize = 20;
  int _visibleCount = _pageSize;

  @override
  void initState() {
    super.initState();
    _patientService.addListener(_onServiceUpdated);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _patientService.syncDoctorFavouriteDoctorsFromApi();
      if (_patientService.allDoctors.isEmpty) {
        _patientService.syncDoctorsFromApi();
      }
    });
  }

  @override
  void dispose() {
    _patientService.removeListener(_onServiceUpdated);
    _searchController.dispose();
    super.dispose();
  }

  void _onServiceUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _handleRefresh() async {
    await Future.wait([
      _patientService.syncDoctorFavouriteDoctorsFromApi(),
      _patientService.syncDoctorsFromApi(),
    ]);
  }

  void _openBrowseDoctors() {
    if (widget.onFindDoctors != null) {
      widget.onFindDoctors!();
      return;
    }
    setState(() {
      _activeTab = 1;
      _visibleCount = _pageSize;
    });
  }

  void _openViewProfile(DoctorModel doc) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (profileCtx) => public_profile.DoctorProfileScreen(
          doctor: doc,
          isDoctorView: true,
          onDoctorReferPatient: () {
            Navigator.of(profileCtx).pop();
            _handleReferPatient(doc);
          },
        ),
      ),
    );
  }

  void _handleReferPatient(DoctorModel doc) {
    if (widget.onReferPatientToDoctor != null) {
      widget.onReferPatientToDoctor!(doc);
      return;
    }
    Navigator.of(context).pop(doc);
  }

  Future<void> _handleToggleFavourite(DoctorModel doc) async {
    final wasFav = _patientService.isDoctorFavouriteSpecialist(doc);
    final ok = await _patientService.toggleDoctorFavouriteSpecialist(doc);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (wasFav
                  ? 'Removed ${doc.displayFullName} from My Favourite Doctors.'
                  : 'Added ${doc.displayFullName} to My Favourite Doctors.')
              : (_patientService.lastDoctorFavouriteActionError ??
                  'Could not update My Favourite Doctors. Please try again.'),
        ),
        backgroundColor: ok ? AppTheme.gsNavy : AppTheme.gsRed,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  List<DoctorModel> get _browsableDoctors {
    return _patientService.allDoctors
        .where((d) =>
            d.isPubliclyEligible &&
            d.isAvailable &&
            !_patientService.isDoctorOwnProfile(d))
        .toList();
  }

  bool get _hasActiveFilters =>
      _searchQuery.isNotEmpty ||
      _selectedSpecialty != 'All' ||
      _selectedCity != 'All' ||
      _selectedClinic != 'All' ||
      _selectedConsultationMode != 'All';

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedSpecialty = 'All';
      _selectedCity = 'All';
      _selectedClinic = 'All';
      _selectedConsultationMode = 'All';
      _visibleCount = _pageSize;
    });
  }

  List<String> _uniqueSortedOptions(Iterable<String> rawValues) {
    final seen = <String>{};
    final list = <String>[];
    for (final v in rawValues) {
      final clean = v.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean.toLowerCase())) {
        list.add(clean);
      }
    }
    list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ['All', ...list];
  }

  List<DoctorModel> _applyFilters(List<DoctorModel> allFavs) {
    return allFavs.where((doc) {
      if (_searchQuery.isNotEmpty) {
        if (!DoctorSearchHelper.matchesDoctorModel(
          doc,
          _searchQuery,
          includePersonalPhone: doc.canViewPersonalPhone,
        )) {
          return false;
        }
      }
      if (_selectedSpecialty != 'All' &&
          doc.specialty.trim().toLowerCase() != _selectedSpecialty.toLowerCase()) {
        return false;
      }
      if (_selectedCity != 'All' &&
          doc.city.trim().toLowerCase() != _selectedCity.toLowerCase()) {
        return false;
      }
      if (_selectedClinic != 'All') {
        final targetClinicLower = _selectedClinic.toLowerCase();
        final assocMatch = doc.associatedClinics.any(
          (ac) => (ac['clinicName'] ?? '').trim().toLowerCase() == targetClinicLower,
        );
        final primaryMatch =
            doc.clinicName.trim().toLowerCase() == targetClinicLower;
        if (!assocMatch && !primaryMatch) {
          return false;
        }
      }
      if (_selectedConsultationMode == 'Online' && !doc.onlineConsultationEnabled) {
        return false;
      }
      if (_selectedConsultationMode == 'In-Person' && !doc.inPersonConsultationEnabled) {
        return false;
      }
      return true;
    }).toList();
  }

  String _getInitials(String name) {
    final cleaned = name.replaceFirst(RegExp(r'^Dr\.?\s+', caseSensitive: false), '').trim();
    final parts = cleaned.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'D';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final allFavourites = _patientService.doctorFavouriteDoctors;
    final browseDoctors = _browsableDoctors;
    final sourceList = _activeTab == 0 ? allFavourites : browseDoctors;

    final specialtyOptions = _uniqueSortedOptions(sourceList.map((d) => d.specialty));
    final cityOptions = _uniqueSortedOptions(sourceList.map((d) => d.city));
    final clinicOptions = _uniqueSortedOptions(
      sourceList.expand((d) => [
        if (d.clinicName.trim().isNotEmpty) d.clinicName.trim(),
        ...d.associatedClinics
            .map((ac) => (ac['clinicName'] ?? '').trim())
            .where((n) => n.isNotEmpty),
      ]),
    );

    // Reset stale dropdown selection if an option disappeared after switching tabs or removing a doctor
    if (!specialtyOptions.contains(_selectedSpecialty)) _selectedSpecialty = 'All';
    if (!cityOptions.contains(_selectedCity)) _selectedCity = 'All';
    if (!clinicOptions.contains(_selectedClinic)) _selectedClinic = 'All';

    final filteredFavourites = _applyFilters(sourceList);
    final pagedFavourites = filteredFavourites.take(_visibleCount).toList();
    final hasMore = filteredFavourites.length > pagedFavourites.length;

    final isLoading = _activeTab == 0 && _patientService.isLoadingDoctorFavourites && allFavourites.isEmpty;
    final errorMsg = _activeTab == 0 ? _patientService.doctorFavouritesError : null;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          key: const Key('doctor_favourites_back_btn'),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: Color(0xFF0F172A)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          children: [
            const Flexible(
              child: Text(
                'My Favourite Doctors',
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (allFavourites.isNotEmpty) ...[
              const SizedBox(width: 8),
              Container(
                key: const Key('doctor_favourites_count_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${allFavourites.length}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.gsNavy,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: LayoutBuilder(
              builder: (ctx, _) {
                final isCompact = (MediaQuery.maybeOf(ctx)?.size.width ?? 400) < 380;
                if (isCompact) {
                  return IconButton(
                    key: const Key('doctor_favourites_find_doctors_top_btn'),
                    tooltip: 'Browse Doctors',
                    onPressed: _openBrowseDoctors,
                    icon: const Icon(Icons.search_rounded, size: 20, color: AppTheme.gsNavy),
                  );
                }
                return TextButton.icon(
                  key: const Key('doctor_favourites_find_doctors_top_btn'),
                  onPressed: _openBrowseDoctors,
                  icon: const Icon(Icons.search_rounded, size: 16),
                  label: const Text(
                    'Browse Doctors',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                );
              },
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: const Color(0xFFE2E8F0)),
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppTheme.gsNavy,
          onRefresh: _handleRefresh,
          child: CustomScrollView(
            key: const Key('doctor_favourites_scroll_view'),
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              // Tab Switcher + Search & Filter Controls
              SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: Container(
                      color: Colors.white,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: GestureDetector(
                                    key: const Key('doctor_fav_doctors_tab_favourites'),
                                    onTap: () => setState(() {
                                      _activeTab = 0;
                                      _visibleCount = _pageSize;
                                    }),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                      decoration: BoxDecoration(
                                        color: _activeTab == 0 ? AppTheme.gsNavy : Colors.transparent,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        'Favourite Doctors (${allFavourites.length})',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: _activeTab == 0 ? Colors.white : AppTheme.textMedium,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: GestureDetector(
                                    key: const Key('doctor_fav_doctors_tab_browse'),
                                    onTap: () => setState(() {
                                      _activeTab = 1;
                                      _visibleCount = _pageSize;
                                    }),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                      decoration: BoxDecoration(
                                        color: _activeTab == 1 ? AppTheme.gsNavy : Colors.transparent,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        'Browse Doctors (${browseDoctors.length})',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: _activeTab == 1 ? Colors.white : AppTheme.textMedium,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (sourceList.isNotEmpty || _hasActiveFilters) ...[
                            const SizedBox(height: 12),
                            Container(
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: TextField(
                                key: const Key('doctor_favourites_search_field'),
                                controller: _searchController,
                                onChanged: (val) => setState(() {
                                  _searchQuery = val.trim();
                                  _visibleCount = _pageSize;
                                }),
                                style: const TextStyle(fontSize: 14, color: Color(0xFF0F172A)),
                                decoration: InputDecoration(
                                  hintText: _activeTab == 0
                                      ? 'Search favourite doctors by name, specialty, clinic...'
                                      : 'Search doctors by name, specialty, city, or clinic...',
                                  hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                                  prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                                  suffixIcon: _searchQuery.isNotEmpty
                                      ? IconButton(
                                          icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
                                          onPressed: () {
                                            _searchController.clear();
                                            setState(() {
                                              _searchQuery = '';
                                              _visibleCount = _pageSize;
                                            });
                                          },
                                        )
                                      : null,
                                  border: InputBorder.none,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                              _buildFilterDropdown(
                                dropdownKey: const Key('doctor_favourites_specialty_filter'),
                                label: 'Specialty',
                                value: _selectedSpecialty,
                                options: specialtyOptions,
                                onChanged: (val) => setState(() {
                                  _selectedSpecialty = val;
                                  _visibleCount = _pageSize;
                                }),
                              ),
                              const SizedBox(width: 8),
                              _buildFilterDropdown(
                                dropdownKey: const Key('doctor_favourites_city_filter'),
                                label: 'City',
                                value: _selectedCity,
                                options: cityOptions,
                                onChanged: (val) => setState(() {
                                  _selectedCity = val;
                                  _visibleCount = _pageSize;
                                }),
                              ),
                              const SizedBox(width: 8),
                              _buildFilterDropdown(
                                dropdownKey: const Key('doctor_favourites_clinic_filter'),
                                label: 'Clinic',
                                value: _selectedClinic,
                                options: clinicOptions,
                                onChanged: (val) => setState(() {
                                  _selectedClinic = val;
                                  _visibleCount = _pageSize;
                                }),
                              ),
                              const SizedBox(width: 8),
                              _buildFilterDropdown(
                                dropdownKey: const Key('doctor_favourites_mode_filter'),
                                label: 'Mode',
                                value: _selectedConsultationMode,
                                options: const ['All', 'Online', 'In-Person'],
                                onChanged: (val) => setState(() {
                                  _selectedConsultationMode = val;
                                  _visibleCount = _pageSize;
                                }),
                              ),
                              if (_hasActiveFilters) ...[
                                const SizedBox(width: 8),
                                TextButton.icon(
                                  key: const Key('doctor_favourites_clear_filters_btn'),
                                  onPressed: _clearFilters,
                                  icon: const Icon(Icons.filter_alt_off_rounded, size: 15),
                                  label: const Text('Clear', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                  style: TextButton.styleFrom(
                                    foregroundColor: AppTheme.gsRed,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  ),
                                ),
                              ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              if (isLoading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(color: AppTheme.gsNavy),
                  ),
                )
              else if (errorMsg != null && sourceList.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildErrorState(errorMsg),
                )
              else if (sourceList.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildEmptyState(),
                )
              else if (filteredFavourites.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildFilteredEmptyState(),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        if (index == pagedFavourites.length) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Center(
                              child: OutlinedButton.icon(
                                key: const Key('doctor_favourites_load_more_btn'),
                                onPressed: () => setState(() => _visibleCount += _pageSize),
                                icon: const Icon(Icons.expand_more_rounded, size: 18),
                                label: Text(
                                  'Load More (${filteredFavourites.length - pagedFavourites.length} remaining)',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.gsNavy,
                                  side: const BorderSide(color: AppTheme.gsNavy),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                          );
                        }
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 860),
                            child: _buildFavouriteDoctorCard(pagedFavourites[index]),
                          ),
                        );
                      },
                      childCount: pagedFavourites.length + (hasMore ? 1 : 0),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterDropdown({
    required Key dropdownKey,
    required String label,
    required String value,
    required List<String> options,
    required ValueChanged<String> onChanged,
  }) {
    final isActive = value != 'All';
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isActive ? AppTheme.gsNavy.withValues(alpha: 0.08) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isActive ? AppTheme.gsNavy : const Color(0xFFCBD5E1),
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: dropdownKey,
          value: value,
          isDense: true,
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 16,
            color: isActive ? AppTheme.gsNavy : const Color(0xFF64748B),
          ),
          style: TextStyle(
            fontSize: 12,
            fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
            color: isActive ? AppTheme.gsNavy : const Color(0xFF334155),
          ),
          items: options.map((opt) {
            return DropdownMenuItem<String>(
              value: opt,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  opt == 'All' ? '$label: All' : opt,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            );
          }).toList(),
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Container(
            key: const Key('doctor_favourites_empty_state'),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: AppTheme.gsRed.withValues(alpha: 0.08),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.favorite_border_rounded,
                    color: AppTheme.gsRed,
                    size: 30,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  _activeTab == 0
                      ? "You haven't added any favourite doctors yet."
                      : 'No doctors available to browse right now.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _activeTab == 0
                      ? 'Save trusted specialists for quick profile access and seamless patient referrals.'
                      : 'Pull down to refresh the specialist directory.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF64748B),
                    height: 1.4,
                  ),
                ),
                if (_activeTab == 0) ...[
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const Key('doctor_favourites_empty_find_doctors_btn'),
                      onPressed: _openBrowseDoctors,
                      icon: const Icon(Icons.search_rounded, size: 18),
                      label: const Text(
                        'Browse Doctors',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilteredEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_off_rounded, size: 42, color: Color(0xFF94A3B8)),
            const SizedBox(height: 12),
            const Text(
              'No favourite doctors match your filters.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _clearFilters,
              icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
              label: const Text('Clear Filters'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.gsNavy,
                side: const BorderSide(color: AppTheme.gsNavy),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 42, color: AppTheme.gsRed),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: Color(0xFF475569)),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: _handleRefresh,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Retry'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAvatar(DoctorModel doc) {
    final hasBytes = doc.photoBytes != null && doc.photoBytes!.isNotEmpty;
    final hasUrl = doc.profileImageUrl != null &&
        doc.profileImageUrl!.trim().isNotEmpty &&
        doc.profileImageUrl!.trim().startsWith('http');

    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: AppTheme.gsNavy,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: hasBytes
          ? Image.memory(doc.photoBytes!, fit: BoxFit.cover)
          : (hasUrl
              ? GsCachedNetworkImage(
                  imageUrl: doc.profileImageUrl!.trim(),
                  fit: BoxFit.cover,
                  cacheWidth: 160,
                  cacheHeight: 160,
                  errorWidget: _buildInitialsAvatar(doc),
                )
              : _buildInitialsAvatar(doc)),
    );
  }

  Widget _buildInitialsAvatar(DoctorModel doc) {
    return Center(
      child: Text(
        _getInitials(doc.displayFullName),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 19,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildFavouriteDoctorCard(DoctorModel doc) {
    final vStatus = doc.verificationStatus.trim().toUpperCase();
    final isVerified = vStatus == 'VERIFIED' || vStatus == 'APPROVED';
    final locationParts = <String>[
      if (doc.city.trim().isNotEmpty) doc.city.trim(),
      if (doc.clinicAddress.trim().isNotEmpty &&
          doc.clinicAddress.trim().toLowerCase() != doc.city.trim().toLowerCase())
        doc.clinicAddress.trim(),
    ];
    final locationLabel = locationParts.join(' • ');
    // Strictly public clinic contact ONLY — NEVER display private personalPhone!
    final publicClinicPhone = doc.formattedClinicContact;

    return Container(
      key: Key('doctor_favourite_card_${doc.id}'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: Photo + Name/Specialty/Qualification + Heart toggle
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildAvatar(doc),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          doc.displayFullName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (isVerified)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFA7F3D0)),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.verified_rounded, size: 12, color: Color(0xFF047857)),
                                SizedBox(width: 3),
                                Text(
                                  'Verified',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF047857),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (doc.specialty.trim().isNotEmpty) doc.specialty.trim(),
                        if (doc.qualification.trim().isNotEmpty) doc.qualification.trim(),
                      ].join(' • '),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.gsNavy,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Builder(
                builder: (_) {
                  final isFav = _patientService.isDoctorFavouriteSpecialist(doc);
                  return IconButton(
                    key: Key('doctor_favourite_heart_btn_${doc.id}'),
                    tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
                    onPressed: () => _handleToggleFavourite(doc),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                    icon: Icon(
                      isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      color: isFav ? AppTheme.gsRed : const Color(0xFF94A3B8),
                      size: 22,
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Associated Clinic(s) & Registered Clinic Contact(s) (handles single & multi-clinic doctors)
          ...() {
            final assocClinics = doc.resolveAssociatedClinicContacts(_patientService.allClinics);
            if (assocClinics.isEmpty) {
              return <Widget>[
                _buildInfoRow(
                  icon: Icons.local_hospital_outlined,
                  text: 'Clinic information not available',
                  color: const Color(0xFF64748B),
                ),
                if (locationLabel.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _buildInfoRow(
                    icon: Icons.location_on_outlined,
                    text: locationLabel,
                    color: const Color(0xFF64748B),
                  ),
                ],
                if (publicClinicPhone.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _buildInfoRow(
                    icon: Icons.phone_outlined,
                    text: 'Clinic Contact: $publicClinicPhone',
                    color: const Color(0xFF047857),
                    fontWeight: FontWeight.w600,
                    singleLine: true,
                  ),
                ],
              ];
            }
            final rows = <Widget>[];
            for (var i = 0; i < assocClinics.length; i++) {
              final c = assocClinics[i];
              final cName = (c['clinicName'] ?? '').trim();
              final cPhone = (c['phone'] ?? '').trim();
              if (i > 0) rows.add(const SizedBox(height: 6));
              if (cName.isNotEmpty) {
                rows.add(
                  _buildInfoRow(
                    icon: Icons.local_hospital_outlined,
                    text: 'Clinic: $cName',
                    color: const Color(0xFF475569),
                    fontWeight: FontWeight.w600,
                  ),
                );
              }
              if (cPhone.isNotEmpty) {
                rows.add(const SizedBox(height: 3));
                rows.add(
                  _buildInfoRow(
                    icon: Icons.phone_outlined,
                    text: cPhone,
                    color: const Color(0xFF047857),
                    fontWeight: FontWeight.w600,
                    singleLine: true,
                  ),
                );
              }
            }
            if (locationLabel.isNotEmpty) {
              rows.add(const SizedBox(height: 4));
              rows.add(
                _buildInfoRow(
                  icon: Icons.location_on_outlined,
                  text: locationLabel,
                  color: const Color(0xFF64748B),
                ),
              );
            }
            return rows;
          }(),

          // Consultation Modes badges
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (doc.onlineConsultationEnabled)
                _buildModePill(
                  icon: Icons.videocam_rounded,
                  label: 'Online',
                  bgColor: const Color(0xFFDBEAFE),
                  fgColor: const Color(0xFF0369A1),
                ),
              if (doc.inPersonConsultationEnabled)
                _buildModePill(
                  icon: Icons.local_hospital_rounded,
                  label: 'In-Person',
                  bgColor: const Color(0xFFECFDF5),
                  fgColor: const Color(0xFF047857),
                ),
            ],
          ),

          const SizedBox(height: 14),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 12),

          // Doctor-scoped Action Buttons ONLY: View Doctor Profile + Refer Patient (NO Book Appointment)
          Row(
            key: Key('doctor_fav_actions_row_${doc.id}'),
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  key: Key('doctor_fav_view_profile_${doc.id}'),
                  onPressed: () => _openViewProfile(doc),
                  icon: const Icon(Icons.person_outline_rounded, size: 15),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'View Doctor Profile',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: Key('doctor_fav_refer_patient_${doc.id}'),
                  onPressed: () => _handleReferPatient(doc),
                  icon: const Icon(Icons.share_outlined, size: 15),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Refer Patient',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: AppTheme.gsNavy, width: 1.3),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String text,
    required Color color,
    FontWeight fontWeight = FontWeight.w500,
    bool singleLine = false,
  }) {
    return Row(
      crossAxisAlignment: singleLine ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: singleLine ? 0 : 1.5),
          child: Icon(icon, size: 14.5, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: singleLine
              ? SingleLinePhoneText(
                  text,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: color,
                    fontWeight: fontWeight,
                  ),
                )
              : Text(
                  text,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: color,
                    fontWeight: fontWeight,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
        ),
      ],
    );
  }

  Widget _buildModePill({
    required IconData icon,
    required String label,
    required Color bgColor,
    required Color fgColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fgColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fgColor,
            ),
          ),
        ],
      ),
    );
  }
}
