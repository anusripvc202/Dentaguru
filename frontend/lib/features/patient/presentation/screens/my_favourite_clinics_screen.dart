import 'package:flutter/material.dart';

import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import '../../../../core/utils/doctor_search_helper.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../widgets/book_visit_flow_dialog.dart';
import 'patient_clinic_profile_screen.dart';
import 'refer_a_friend_screen.dart';

/// Dedicated "My Favourite Clinics" screen for the logged-in patient.
///
/// - Tab 0 ("My Favourite Clinics"): Shows ONLY clinics favourited by the currently logged-in patient.
/// - Tab 1 ("All Clinics"): Lets patients browse registered clinics and toggle Add/Remove Favourites.
/// - Zero dummy/static fallback data; clean empty state when the patient has no favourite clinics.
class MyFavouriteClinicsScreen extends StatefulWidget {
  final int initialTabIndex; // 0 = My Favourite Clinics, 1 = All Clinics

  const MyFavouriteClinicsScreen({
    super.key,
    this.initialTabIndex = 0,
  });

  @override
  State<MyFavouriteClinicsScreen> createState() => _MyFavouriteClinicsScreenState();
}

class _MyFavouriteClinicsScreenState extends State<MyFavouriteClinicsScreen> {
  final PatientProblemService _service = PatientProblemService();
  final TextEditingController _searchController = TextEditingController();

  late int _activeTab;
  bool _isRefreshing = false;
  String? _syncError;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTabIndex.clamp(0, 1);
    _service.addListener(_onServiceUpdated);
    _refreshData();
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceUpdated);
    _searchController.dispose();
    super.dispose();
  }

  void _onServiceUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshData() async {
    if (_isRefreshing) return;
    if (mounted) {
      setState(() {
        _isRefreshing = true;
        _syncError = null;
      });
    }
    try {
      await Future.wait([
        _service.syncClinicsFromApi(),
        _service.syncMyFavouriteClinicsFromApi(),
      ]);
      if (mounted && !ApiService().lastFetchClinicsSucceeded && _service.allClinics.isEmpty) {
        setState(() {
          _syncError = 'Unable to load clinics right now. Please check your connection and try again.';
        });
      }
    } catch (_) {
      if (mounted && _service.allClinics.isEmpty) {
        setState(() {
          _syncError = 'Unable to load clinics right now. Please check your connection and try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  Future<void> _toggleFavourite(ClinicModel clinic) async {
    final clinicKey = clinic.id.isNotEmpty ? clinic.id : clinic.userId;
    final wasFav = _service.isClinicFavourite(clinicKey);

    if (wasFav) {
      final ok = await _service.removeClinicFromMyFavourites(clinic);
      if (!mounted) return;
      if (ok) {
        _showToast('${clinic.clinicName} removed from Favourite Clinics.');
      } else {
        _showToast(
          'Unable to remove ${clinic.clinicName} from Favourite Clinics. Please try again.',
          isError: true,
        );
      }
    } else {
      final ok = await _service.addClinicToMyFavourites(clinic);
      if (!mounted) return;
      if (ok) {
        _showToast('${clinic.clinicName} added to Favourite Clinics.');
      } else {
        _showToast(
          'Unable to add ${clinic.clinicName} to Favourite Clinics. Please try again.',
          isError: true,
        );
      }
    }
  }

  void _openClinicBookingFlow(ClinicModel clinic) {
    BookVisitFlowDialog.show(
      context,
      preselectedClinic: clinic,
      onBookingSuccess: () {
        _service.syncAppointmentsFromApi();
        _service.syncNotificationsFromApi(role: 'Patient');
      },
    );
  }

  void _openClinicReferralFlow(ClinicModel clinic) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReferAFriendScreen(preselectedClinic: clinic),
      ),
    );
  }

  void _showToast(String msg, {bool isError = false}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppTheme.gsRed : AppTheme.gsNavy,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  List<ClinicModel> _filterClinics(List<ClinicModel> source) {
    final raw = _searchQuery.trim();
    if (raw.isEmpty) return source;
    return source.where((c) {
      final docs = _service.getDoctorsForClinic(c);
      return DoctorSearchHelper.matchesClinicModel(
        c,
        raw,
        associatedDoctors: docs,
      );
    }).toList();
  }

  void _openClinicProfileSheet(ClinicModel clinic, List<DoctorModel> doctors) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PatientClinicProfileScreen(
          clinic: clinic,
          initialDoctors: doctors,
        ),
      ),
    );
  }

  Widget _buildClinicLogo(ClinicModel clinic, {double size = 54}) {
    final url = clinic.coverImageUrl.trim();
    if (url.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: GsCachedNetworkImage(
          imageUrl: url,
          width: size,
          height: size,
          cacheWidth: (size * 2).round(),
          fit: BoxFit.cover,
          errorWidget: _clinicFallbackAvatar(size),
        ),
      );
    }
    return _clinicFallbackAvatar(size);
  }

  Widget _clinicFallbackAvatar(double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppTheme.gsNavy.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.14)),
      ),
      child: Icon(
        Icons.local_hospital_rounded,
        color: AppTheme.gsNavy,
        size: size * 0.5,
      ),
    );
  }

  Widget _buildClinicCard(ClinicModel clinic) {
    final clinicKey = clinic.id.isNotEmpty ? clinic.id : clinic.userId;
    final isFav = _service.isClinicFavourite(clinicKey);
    final doctors = _service.getDoctorsForClinic(clinic);
    final address = clinic.displayAddress;
    final rawCityDistrict = clinic.cityAndDistrict;
    final pin = clinic.pincode.trim();
    final cityDistrict = [
      if (rawCityDistrict.isNotEmpty) rawCityDistrict,
      if (pin.isNotEmpty && !rawCityDistrict.contains(pin)) pin,
    ].join(' · ');
    final phone = clinic.phone.trim();

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => _openClinicProfileSheet(clinic, doctors),
      child: Container(
      key: Key('favourite_clinic_card_${clinic.id}'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.025),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: Clinic image/logo + Name + City/District + Heart icon
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildClinicLogo(clinic, size: 54),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      clinic.clinicName.isNotEmpty ? clinic.clinicName : 'Clinic',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (cityDistrict.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(Icons.location_city_outlined, size: 13.5, color: AppTheme.gsNavy),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              cityDistrict,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.gsNavy,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                key: Key('clinic_fav_heart_${clinic.id}'),
                tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
                onPressed: () => _toggleFavourite(clinic),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: Icon(
                  isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: isFav ? AppTheme.gsRed : const Color(0xFF94A3B8),
                  size: 24,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Address & location
          if (address.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.location_on_outlined, size: 15, color: Color(0xFF64748B)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      address,
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.3),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),

          // Contact number
          if (phone.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  const Icon(Icons.phone_outlined, size: 14.5, color: Color(0xFF64748B)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SingleLinePhoneText(
                      phone,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                    ),
                  ),
                ],
              ),
            ),

          // Associated doctors (if available)
          if (doctors.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 3),
                  child: Icon(Icons.medical_services_outlined, size: 14.5, color: AppTheme.gsNavy),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ...doctors.take(3).map((d) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              d.name,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textDark,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          )),
                      if (doctors.length > 3)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.gsNavy.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '+${doctors.length - 3} more',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.gsNavy,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 12),

          // Two separate action buttons side-by-side: Book Appointment (primary) | Refer Friend (secondary)
          Row(
            key: Key('fav_clinic_actions_row_${clinic.id}'),
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  key: Key('fav_clinic_book_appointment_${clinic.id}'),
                  onPressed: () => _openClinicBookingFlow(clinic),
                  icon: const Icon(Icons.calendar_month_rounded, size: 15),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Book Appointment',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: Key('fav_clinic_refer_friend_${clinic.id}'),
                  onPressed: () => _openClinicReferralFlow(clinic),
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 15),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Refer Friend',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: AppTheme.gsNavy, width: 1.3),
                    padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded, size: 42, color: AppTheme.gsRed),
            const SizedBox(height: 12),
            Text(
              _syncError ?? 'Unable to load clinics right now.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTheme.textDark),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              key: const Key('explore_clinics_retry_btn'),
              onPressed: _refreshData,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry', style: TextStyle(fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final isFavTab = _activeTab == 0;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: AppTheme.gsNavy.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.local_hospital_outlined,
                color: AppTheme.gsNavy,
                size: 32,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              isFavTab ? context.pl10n.t('no_favourite_clinics') : context.pl10n.t('no_doctors_clinics_found'),
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppTheme.textDark,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              isFavTab
                  ? context.pl10n.t('no_favourite_clinics')
                  : context.pl10n.t('no_doctors_clinics_found'),
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF64748B),
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            if (isFavTab) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                key: const Key('fav_clinics_explore_cta'),
                onPressed: () => setState(() => _activeTab = 1),
                icon: const Icon(Icons.search_rounded, size: 18),
                label: Text(context.pl10n.t('browse_all_clinics')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final favClinics = _service.myFavouriteClinics;
    final allClinics = _service.allClinics;
    final displayed = _filterClinics(_activeTab == 0 ? favClinics : allClinics);

    return PatientLocaleScope(
      child: Builder(
        builder: (context) {
          final l10n = context.pl10n;
          return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.textDark,
        elevation: 0,
        surfaceTintColor: Colors.white,
        title: Text(
          l10n.t('my_favourite_clinics'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: l10n.t('retry'),
            onPressed: _isRefreshing ? null : _refreshData,
            icon: _isRefreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            children: [
              // Tab Switcher + Search
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Column(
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
                              key: const Key('clinics_tab_favourites'),
                              onTap: () => setState(() => _activeTab = 0),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                decoration: BoxDecoration(
                                  color: _activeTab == 0 ? AppTheme.gsNavy : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${l10n.t('favourite_clinics')} (${favClinics.length})',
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
                              key: const Key('clinics_tab_all'),
                              onTap: () => setState(() => _activeTab = 1),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                decoration: BoxDecoration(
                                  color: _activeTab == 1 ? AppTheme.gsNavy : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${l10n.t('explore_clinics')} (${allClinics.length})',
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
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('fav_clinics_search_input'),
                      controller: _searchController,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        hintText: l10n.t('search_clinics_hint'),
                        hintStyle: const TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear_rounded, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _refreshData,
                  child: displayed.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            if (_syncError != null && _activeTab == 1)
                              _buildErrorState()
                            else
                              _buildEmptyState(),
                          ],
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                          itemCount: displayed.length,
                          itemBuilder: (_, index) => _buildClinicCard(displayed[index]),
                        ),
                ),
              ),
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
}
