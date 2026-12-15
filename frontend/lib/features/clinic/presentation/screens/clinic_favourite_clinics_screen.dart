import 'package:flutter/material.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../patient/presentation/screens/doctor_profile_screen.dart' as public_profile;

/// GS HEALTH – Clinic Dashboard: My Favourite Clinics Screen
///
/// Mirrors the Patient Dashboard Favourite Clinics UX pattern with strict
/// clinic-account isolation, immediate heart icon updates, duplicate prevention,
/// own-clinic exclusion, real-time search, and click-to-open Clinic Details.
class ClinicFavouriteClinicsScreen extends StatefulWidget {
  final ValueChanged<ClinicModel>? onReferPatientToClinic;

  const ClinicFavouriteClinicsScreen({
    super.key,
    this.onReferPatientToClinic,
  });

  @override
  State<ClinicFavouriteClinicsScreen> createState() => _ClinicFavouriteClinicsScreenState();
}

class _ClinicFavouriteClinicsScreenState extends State<ClinicFavouriteClinicsScreen> {
  final PatientProblemService _service = PatientProblemService();
  final TextEditingController _searchController = TextEditingController();

  int _activeTab = 0; // 0 = Favourite Clinics, 1 = Explore Clinics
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
        _service.syncClinicFavouriteClinicsFromApi(),
        if (forceCatalog || _service.allClinics.isEmpty) _service.syncClinicsFromApi(),
        if (forceCatalog || _service.allDoctors.isEmpty) _service.syncDoctorsFromApi(),
      ]);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  List<ClinicModel> get _explorableOtherClinics {
    return _service.allClinics
        .where((c) => (c.id.trim().isNotEmpty || c.userId.trim().isNotEmpty) && !_service.isOwnClinicRecord(c))
        .toList();
  }

  List<ClinicModel> _filterClinics(List<ClinicModel> source) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return source;
    return source.where((c) {
      if (c.clinicName.toLowerCase().contains(q)) return true;
      if (c.displayAddress.toLowerCase().contains(q)) return true;
      if (c.city.toLowerCase().contains(q)) return true;
      if (c.district.toLowerCase().contains(q)) return true;
      if (c.state.toLowerCase().contains(q)) return true;
      if (c.pincode.toLowerCase().contains(q)) return true;
      if (c.phone.toLowerCase().contains(q)) return true;
      if (c.services.any((s) => s.toLowerCase().contains(q))) return true;
      final docs = _service.getDoctorsForClinic(c);
      return docs.any(
        (d) => d.name.toLowerCase().contains(q) || d.specialty.toLowerCase().contains(q),
      );
    }).toList();
  }

  Future<void> _handleToggleFavourite(ClinicModel clinic) async {
    final clinicKey = clinic.id.isNotEmpty ? clinic.id : clinic.userId;
    final wasFav = _service.isClinicFavouriteClinic(clinicKey);
    final ok = await _service.toggleClinicFavouriteClinic(clinic);
    if (!mounted) return;
    _showToast(
      ok
          ? (wasFav
              ? 'Removed ${clinic.clinicName} from Favourite Clinics.'
              : 'Added ${clinic.clinicName} to Favourite Clinics.')
          : (_service.lastClinicFavouriteClinicActionError ??
              'Could not update Favourite Clinics. Please try again.'),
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

  Widget _buildClinicImage(ClinicModel clinic, {double size = 56}) {
    final url = clinic.coverImageUrl.trim();
    if (url.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.network(
          url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _clinicFallbackAvatar(size),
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

  void _openClinicDetailsSheet(ClinicModel clinic) {
    final clinicKey = clinic.id.isNotEmpty ? clinic.id : clinic.userId;
    final associatedDoctors = _service.getDoctorsForClinic(clinic);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final isFav = _service.isClinicFavouriteClinic(clinicKey);
            final cityLine = [
              if (clinic.city.trim().isNotEmpty) clinic.city.trim(),
              if (clinic.state.trim().isNotEmpty) clinic.state.trim(),
            ].join(', ');

            return SafeArea(
              child: Material(
                key: Key('clinic_fav_details_sheet_${clinic.id}'),
                color: Colors.white,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.85,
                    maxWidth: 680,
                  ),
                  child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFCBD5E1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildClinicImage(clinic, size: 62),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        clinic.clinicName,
                                        style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.textDark,
                                        ),
                                      ),
                                      if (cityLine.isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          cityLine,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.gsNavy,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                IconButton(
                                  key: Key('clinic_fav_details_heart_${clinic.id}'),
                                  tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
                                  onPressed: () async {
                                    await _handleToggleFavourite(clinic);
                                    if (ctx.mounted) setSheetState(() {});
                                  },
                                  icon: Icon(
                                    isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                    color: isFav ? AppTheme.gsRed : const Color(0xFF94A3B8),
                                    size: 26,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            if (clinic.displayAddress.trim().isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.location_on_outlined, size: 18, color: AppTheme.gsRed),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        clinic.displayAddress.trim(),
                                        style: const TextStyle(fontSize: 13.5, color: Color(0xFF475569), height: 1.4),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (clinic.phone.trim().isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Row(
                                  children: [
                                    const Icon(Icons.phone_outlined, size: 18, color: AppTheme.gsNavy),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: SingleLinePhoneText(
                                        clinic.phone.trim(),
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.textDark,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (clinic.services.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              const Text(
                                'Departments & Services',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.gsNavy,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: clinic.services
                                    .map(
                                      (s) => Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF1F5F9),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Text(
                                          s,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.textDark,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ],
                            if (associatedDoctors.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              Text(
                                'Associated Doctors (${associatedDoctors.length})',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.gsNavy,
                                ),
                              ),
                              const SizedBox(height: 8),
                              ...associatedDoctors.map(
                                (doc) => ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  leading: CircleAvatar(
                                    backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.1),
                                    child: Text(
                                      doc.name.isNotEmpty ? doc.name[0].toUpperCase() : 'D',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.gsNavy,
                                      ),
                                    ),
                                  ),
                                  title: Text(
                                    doc.name,
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                  ),
                                  subtitle: Text(
                                    doc.specialty,
                                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                                  ),
                                  trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF64748B)),
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    _openDoctorProfile(doc);
                                  },
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () async {
                                      await _handleToggleFavourite(clinic);
                                      if (ctx.mounted) setSheetState(() {});
                                    },
                                    icon: Icon(
                                      isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                      size: 16,
                                      color: isFav ? AppTheme.gsRed : AppTheme.gsNavy,
                                    ),
                                    label: Text(
                                      isFav ? 'Remove Favourite' : 'Add to Favourites',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w700),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: isFav ? AppTheme.gsRed : AppTheme.gsNavy,
                                      side: BorderSide(color: isFav ? AppTheme.gsRed : AppTheme.gsNavy),
                                      padding: const EdgeInsets.symmetric(vertical: 12),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                  ),
                                ),
                                if (widget.onReferPatientToClinic != null) ...[
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      onPressed: () {
                                        Navigator.of(ctx).pop();
                                        widget.onReferPatientToClinic!(clinic);
                                      },
                                      icon: const Icon(Icons.send_rounded, size: 15),
                                      label: const Text(
                                        'Refer Patient',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontWeight: FontWeight.w700),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.gsNavy,
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(vertical: 12),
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

  Widget _buildClinicCard(ClinicModel clinic) {
    final clinicKey = clinic.id.isNotEmpty ? clinic.id : clinic.userId;
    final isFav = _service.isClinicFavouriteClinic(clinicKey);
    final associatedDoctors = _service.getDoctorsForClinic(clinic);
    final cityLine = [
      if (clinic.city.trim().isNotEmpty) clinic.city.trim(),
      if (clinic.state.trim().isNotEmpty) clinic.state.trim(),
    ].join(', ');

    return Material(
      key: Key('clinic_fav_clinic_card_${clinic.id}'),
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: () => _openClinicDetailsSheet(clinic),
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
                  _buildClinicImage(clinic),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          clinic.clinicName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textDark,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (cityLine.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              const Icon(Icons.apartment_rounded, size: 14, color: AppTheme.gsNavy),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  cityLine,
                                  style: const TextStyle(
                                    fontSize: 13,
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
                  const SizedBox(width: 6),
                  IconButton(
                    key: Key('clinic_fav_clinic_heart_${clinic.id}'),
                    tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
                    onPressed: () => _handleToggleFavourite(clinic),
                    icon: Icon(
                      isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      color: isFav ? AppTheme.gsRed : const Color(0xFF94A3B8),
                      size: 24,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (clinic.displayAddress.trim().isNotEmpty)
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
                          clinic.displayAddress.trim(),
                          style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              if (clinic.phone.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.phone_outlined, size: 16, color: Color(0xFF64748B)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SingleLinePhoneText(
                          clinic.phone.trim(),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (associatedDoctors.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 6),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: associatedDoctors.take(3).map((d) {
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          d.name,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      key: Key('clinic_fav_view_clinic_${clinic.id}'),
                      onPressed: () => _openClinicDetailsSheet(clinic),
                      icon: const Icon(Icons.visibility_outlined, size: 16),
                      label: const Text(
                        'View Details',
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
                  if (widget.onReferPatientToClinic != null) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: Key('clinic_fav_refer_clinic_${clinic.id}'),
                        onPressed: () => widget.onReferPatientToClinic!(clinic),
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
                    : (isFavouritesTab ? Icons.favorite_border_rounded : Icons.local_hospital_outlined),
                size: 32,
                color: AppTheme.gsNavy,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              hasSearch
                  ? 'No Matching Clinics'
                  : (isFavouritesTab ? 'No Favourite Clinics Yet' : 'No Other Clinics Available'),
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
                  ? 'Try searching by a different clinic name, city, address, or pincode.'
                  : (isFavouritesTab
                      ? 'Explore verified partner clinics and tap the heart icon to save them here.'
                      : 'Other verified clinics will appear here once registered and approved.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13.5, color: Color(0xFF64748B), height: 1.4),
            ),
            if (isFavouritesTab && !hasSearch) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                key: const Key('clinic_fav_clinics_explore_cta'),
                onPressed: () => setState(() => _activeTab = 1),
                icon: const Icon(Icons.explore_outlined, size: 18),
                label: const Text(
                  'Explore Clinics',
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
    final favouriteClinics = _service.clinicFavouriteClinics;
    final exploreClinics = _explorableOtherClinics;
    final activeSource = _activeTab == 0 ? favouriteClinics : exploreClinics;
    final filtered = _filterClinics(activeSource);
    final isLoading = (_service.isLoadingClinicFavouriteClinics || _isRefreshing) && activeSource.isEmpty;
    final errorMsg = _activeTab == 0 ? _service.clinicFavouriteClinicsError : null;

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
                          key: const Key('clinic_fav_clinics_back_btn'),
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
                          'My Favourite Clinics',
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
                        key: const Key('clinic_fav_clinics_refresh_btn'),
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

                // Tabs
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
                          key: const Key('clinic_fav_clinics_tab_saved'),
                          label: 'Favourite Clinics (${favouriteClinics.length})',
                          selected: _activeTab == 0,
                          onTap: () => setState(() => _activeTab = 0),
                        ),
                        _buildTabPill(
                          key: const Key('clinic_fav_clinics_tab_explore'),
                          label: 'Explore Clinics (${exploreClinics.length})',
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
                    key: const Key('clinic_fav_clinics_search_input'),
                    controller: _searchController,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    decoration: InputDecoration(
                      hintText: 'Search clinics by name, city, address, or pincode...',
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
                                    itemBuilder: (_, idx) => _buildClinicCard(filtered[idx]),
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
