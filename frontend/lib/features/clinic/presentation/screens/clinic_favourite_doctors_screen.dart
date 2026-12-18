import 'package:flutter/material.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import '../../../../core/utils/doctor_search_helper.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../patient/presentation/screens/doctor_profile_screen.dart' as public_profile;

/// GS HEALTH – Clinic Dashboard: My Favourite Doctors Screen
///
/// Mirrors the Patient Dashboard Favourite Doctors UX pattern with strict
/// clinic-account isolation, immediate heart icon updates, duplicate prevention,
/// real-time search, and click-to-open existing Doctor Profile screen.
class ClinicFavouriteDoctorsScreen extends StatefulWidget {
  final ValueChanged<DoctorModel>? onReferPatientToDoctor;

  const ClinicFavouriteDoctorsScreen({
    super.key,
    this.onReferPatientToDoctor,
  });

  @override
  State<ClinicFavouriteDoctorsScreen> createState() => _ClinicFavouriteDoctorsScreenState();
}

class _ClinicFavouriteDoctorsScreenState extends State<ClinicFavouriteDoctorsScreen> {
  final PatientProblemService _service = PatientProblemService();
  final TextEditingController _searchController = TextEditingController();

  int _activeTab = 0; // 0 = Favourite Doctors, 1 = Browse Doctors
  String _searchQuery = '';
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceUpdated);
    _refreshData(forceCatalog: false);
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceUpdated);
    _searchController.dispose();
    super.dispose();
  }

  void _onServiceUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _refreshData({bool forceCatalog = true}) async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    try {
      await Future.wait([
        _service.syncClinicFavouriteDoctorsFromApi(),
        if (forceCatalog || _service.allDoctors.isEmpty) _service.syncDoctorsFromApi(),
      ]);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  List<DoctorModel> get _browsableDoctors {
    return _service.allDoctors
        .where((d) =>
            d.id.trim().isNotEmpty &&
            !d.isDeleted &&
            d.accountStatus.toUpperCase() != 'DELETED' &&
            d.isAvailable)
        .toList();
  }

  List<DoctorModel> _filterDoctors(List<DoctorModel> source) {
    final raw = _searchQuery.trim();
    if (raw.isEmpty) return source;
    return source
        .where((d) => DoctorSearchHelper.matchesDoctorModel(
              d,
              raw,
              includePersonalPhone: d.canViewPersonalPhone,
            ))
        .toList();
  }

  Future<void> _handleToggleFavourite(DoctorModel doc) async {
    final wasFav = _service.isClinicFavouriteDoctor(doc);
    final ok = await _service.toggleClinicFavouriteDoctor(doc);
    if (!mounted) return;
    _showToast(
      ok
          ? (wasFav
              ? 'Removed ${doc.name} from Favourite Doctors.'
              : 'Added ${doc.name} to Favourite Doctors.')
          : (_service.lastClinicFavouriteDoctorActionError ??
              'Could not update Favourite Doctors. Please try again.'),
      isError: !ok,
    );
  }

  void _openDoctorProfile(DoctorModel doc) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => public_profile.DoctorProfileScreen(
          doctor: doc,
          isClinicView: true,
        ),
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

  Widget _buildDoctorAvatar(DoctorModel doc, {double size = 56}) {
    final photoUrl = (doc.profileImageUrl ?? '').trim();
    if (doc.photoBytes != null && doc.photoBytes!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.memory(
          doc.photoBytes!,
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      );
    }
    if (photoUrl.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: GsCachedNetworkImage(
          imageUrl: photoUrl,
          width: size,
          height: size,
          cacheWidth: (size * 2).round(),
          fit: BoxFit.cover,
          errorWidget: _avatarFallback(doc, size),
        ),
      );
    }
    return _avatarFallback(doc, size);
  }

  Widget _avatarFallback(DoctorModel doc, double size) {
    final cleanName = doc.name.replaceFirst(RegExp(r'^Dr\.?\s*', caseSensitive: false), '').trim();
    final initial = cleanName.isNotEmpty ? cleanName[0].toUpperCase() : 'D';
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppTheme.gsNavy.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.14)),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          fontSize: size * 0.38,
          fontWeight: FontWeight.w800,
          color: AppTheme.gsNavy,
        ),
      ),
    );
  }

  String _formatLocation(DoctorModel doc) {
    final parts = <String>[
      if (doc.clinicAddress.trim().isNotEmpty) doc.clinicAddress.trim(),
      if (doc.city.trim().isNotEmpty &&
          !doc.clinicAddress.toLowerCase().contains(doc.city.trim().toLowerCase()))
        doc.city.trim(),
      if (doc.state.trim().isNotEmpty &&
          !doc.clinicAddress.toLowerCase().contains(doc.state.trim().toLowerCase()))
        doc.state.trim(),
      if (doc.pincode.trim().isNotEmpty && !doc.clinicAddress.contains(doc.pincode.trim()))
        doc.pincode.trim(),
    ];
    return parts.join(', ');
  }

  Widget _buildDoctorCard(DoctorModel doc) {
    final isFav = _service.isClinicFavouriteDoctor(doc);
    final locationText = _formatLocation(doc);
    final clinicContact = doc.formattedClinicContact.trim();
    final qualAndExp = [
      if (doc.qualification.trim().isNotEmpty) doc.qualification.trim(),
      if (doc.experienceYears > 0) '${doc.experienceYears} yrs exp',
    ].join(' • ');

    return Material(
      key: Key('clinic_fav_doctor_card_${doc.id}'),
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: () => _openDoctorProfile(doc),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildDoctorAvatar(doc),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          doc.name,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textDark,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          doc.specialty.isNotEmpty ? doc.specialty : 'Specialist',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.gsNavy,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (qualAndExp.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            qualAndExp,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF475569),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    key: Key('clinic_fav_doctor_heart_${doc.id}'),
                    tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
                    onPressed: () => _handleToggleFavourite(doc),
                    icon: Icon(
                      isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      color: isFav ? AppTheme.gsRed : const Color(0xFF94A3B8),
                      size: 24,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Associated Clinic(s) & Registered Clinic Contact(s) (handles single & multi-clinic doctors)
              ...() {
                final assocClinics = doc.resolveAssociatedClinicContacts(_service.allClinics);
                if (assocClinics.isEmpty) {
                  return <Widget>[
                    if (locationText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 1.5),
                              child: Icon(Icons.location_on_outlined, size: 16, color: Color(0xFF64748B)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                locationText,
                                style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (clinicContact.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            const Icon(Icons.phone_outlined, size: 16, color: Color(0xFF047857)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SingleLinePhoneText(
                                clinicContact,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF047857),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ];
                }
                final rows = <Widget>[];
                for (final c in assocClinics) {
                  final cName = (c['clinicName'] ?? '').trim();
                  final cPhone = (c['phone'] ?? '').trim();
                  if (cName.isNotEmpty) {
                    rows.add(
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            const Icon(Icons.local_hospital_outlined, size: 16, color: AppTheme.gsNavy),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                cName,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textDark,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  if (cPhone.isNotEmpty) {
                    rows.add(
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            const Icon(Icons.phone_outlined, size: 15, color: Color(0xFF047857)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SingleLinePhoneText(
                                cPhone,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF047857),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                }
                if (locationText.isNotEmpty) {
                  rows.add(
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 1.5),
                            child: Icon(Icons.location_on_outlined, size: 16, color: Color(0xFF64748B)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              locationText,
                              style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return rows;
              }(),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      key: Key('clinic_fav_view_doctor_${doc.id}'),
                      onPressed: () => _openDoctorProfile(doc),
                      icon: const Icon(Icons.person_outline_rounded, size: 16),
                      label: const Text(
                        'View Profile',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  if (widget.onReferPatientToDoctor != null) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: Key('clinic_fav_refer_doctor_${doc.id}'),
                        onPressed: () => widget.onReferPatientToDoctor!(doc),
                        icon: const Icon(Icons.send_rounded, size: 15),
                        label: const Text(
                          'Refer Patient',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.gsNavy,
                          side: const BorderSide(color: AppTheme.gsNavy, width: 1.3),
                          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState({required bool isFavouritesTab}) {
    final hasSearch = _searchQuery.trim().isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 44),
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
              child: Icon(
                hasSearch
                    ? Icons.search_off_rounded
                    : (isFavouritesTab ? Icons.favorite_border_rounded : Icons.medical_services_outlined),
                size: 32,
                color: AppTheme.gsNavy,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              hasSearch
                  ? 'No Matching Doctors'
                  : (isFavouritesTab ? 'No Favourite Doctors Yet' : 'No Doctors Available'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppTheme.textDark,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              hasSearch
                  ? 'Try searching by a different doctor name, specialty, clinic, or city.'
                  : (isFavouritesTab
                      ? 'Browse verified specialists and tap the heart icon to save them for quick access.'
                      : 'Verified doctors will appear here once available.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13.5, color: Color(0xFF64748B), height: 1.4),
            ),
            if (isFavouritesTab && !hasSearch) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                key: const Key('clinic_fav_doctors_browse_cta'),
                onPressed: () => setState(() => _activeTab = 1),
                icon: const Icon(Icons.search_rounded, size: 18),
                label: const Text(
                  'Browse Doctors',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTabPill({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
          decoration: BoxDecoration(
            color: selected ? AppTheme.gsNavy : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : AppTheme.gsNavy,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final favouriteDoctors = _service.clinicFavouriteDoctors;
    final browsableDoctors = _browsableDoctors;
    final activeSource = _activeTab == 0 ? favouriteDoctors : browsableDoctors;
    final filtered = _filterDoctors(activeSource);
    final isLoading = (_service.isLoadingClinicFavouriteDoctors || _isRefreshing) && activeSource.isEmpty;
    final errorMsg = _activeTab == 0 ? _service.clinicFavouriteDoctorsError : null;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(
                    children: [
                      Material(
                        color: Colors.white,
                        shape: const CircleBorder(),
                        child: InkWell(
                          key: const Key('clinic_fav_doctors_back_btn'),
                          onTap: () => Navigator.of(context).pop(),
                          customBorder: const CircleBorder(),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: const Icon(Icons.arrow_back_rounded, size: 20, color: AppTheme.gsNavy),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'My Favourite Doctors',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textDark,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('clinic_fav_doctors_refresh_btn'),
                        tooltip: 'Refresh',
                        onPressed: _refreshData,
                        icon: _isRefreshing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsNavy),
                              )
                            : const Icon(Icons.refresh_rounded, color: AppTheme.gsNavy),
                      ),
                    ],
                  ),
                ),

                // Tabs matching Patient Dashboard Favourite Clinics/Doctors
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        _buildTabPill(
                          key: const Key('clinic_fav_doctors_tab_saved'),
                          label: 'Favourite Doctors (${favouriteDoctors.length})',
                          selected: _activeTab == 0,
                          onTap: () => setState(() => _activeTab = 0),
                        ),
                        _buildTabPill(
                          key: const Key('clinic_fav_doctors_tab_browse'),
                          label: 'Browse Doctors (${browsableDoctors.length})',
                          selected: _activeTab == 1,
                          onTap: () => setState(() => _activeTab = 1),
                        ),
                      ],
                    ),
                  ),
                ),

                // Search bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                  child: TextField(
                    key: const Key('clinic_fav_doctors_search_input'),
                    controller: _searchController,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    decoration: InputDecoration(
                      hintText: 'Search doctors by name, specialty, clinic, or city...',
                      hintStyle: const TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
                      prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 20),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.4),
                      ),
                    ),
                  ),
                ),

                // Content List
                Expanded(
                  child: RefreshIndicator(
                    color: AppTheme.gsNavy,
                    onRefresh: _refreshData,
                    child: isLoading
                        ? const Center(
                            child: CircularProgressIndicator(color: AppTheme.gsNavy),
                          )
                        : (errorMsg != null && filtered.isEmpty)
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 36),
                                      const SizedBox(height: 10),
                                      Text(
                                        errorMsg,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(fontSize: 14, color: AppTheme.textDark),
                                      ),
                                      const SizedBox(height: 14),
                                      ElevatedButton(
                                        onPressed: _refreshData,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppTheme.gsNavy,
                                          foregroundColor: Colors.white,
                                        ),
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : filtered.isEmpty
                                ? ListView(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    children: [_buildEmptyState(isFavouritesTab: _activeTab == 0)],
                                  )
                                : ListView.builder(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                                    itemCount: filtered.length,
                                    itemBuilder: (_, idx) => _buildDoctorCard(filtered[idx]),
                                  ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
