import 'package:flutter/material.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/clinic_directions_helper.dart';
import '../widgets/book_visit_flow_dialog.dart';
import 'doctor_profile_screen.dart';
import 'refer_a_friend_screen.dart';

/// Full-screen Clinic Profile Page for the Patient Mobile App.
/// Displays registered clinic information, interactive map/directions,
/// about/services/specialties, associated doctors (with DoctorProfileScreen navigation),
/// and booking/referral/call/favourite actions.
class PatientClinicProfileScreen extends StatefulWidget {
  final ClinicModel clinic;
  final List<DoctorModel> initialDoctors;

  const PatientClinicProfileScreen({
    super.key,
    required this.clinic,
    this.initialDoctors = const [],
  });

  @override
  State<PatientClinicProfileScreen> createState() =>
      _PatientClinicProfileScreenState();
}

class _PatientClinicProfileScreenState
    extends State<PatientClinicProfileScreen> {
  final PatientProblemService _service = PatientProblemService();

  late ClinicModel _clinic;
  Map<String, dynamic> _rawClinicMeta = const {};
  List<DoctorModel> _doctors = const [];
  bool _isLoading = true;
  String? _loadError;
  bool _isTogglingFavourite = false;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _clinic = widget.clinic;
    _doctors = _mergeInitialDoctors();
    _service.addListener(_onServiceChanged);
    _loadClinicDetails();
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    // Pick up any fresher ClinicModel from service cache if available.
    final updated = _findLatestClinicInService();
    setState(() {
      if (updated != null) {
        _clinic = updated;
      }
    });
  }

  ClinicModel? _findLatestClinicInService() {
    final targetId = _clinic.id.trim();
    final targetUserId = _clinic.userId.trim();
    for (final c in _service.allClinics) {
      if ((targetId.isNotEmpty && c.id.trim() == targetId) ||
          (targetUserId.isNotEmpty && c.userId.trim() == targetUserId)) {
        return c;
      }
    }
    return null;
  }

  List<DoctorModel> _mergeInitialDoctors() {
    final seen = <String>{};
    final merged = <DoctorModel>[];
    for (final d in [...widget.initialDoctors, ..._service.getDoctorsForClinic(_clinic)]) {
      final key = d.id.trim().isNotEmpty ? d.id.trim() : d.name.trim().toLowerCase();
      if (key.isNotEmpty && seen.add(key)) {
        merged.add(d);
      }
    }
    return merged;
  }

  String get _effectiveClinicId =>
      _clinic.id.trim().isNotEmpty ? _clinic.id.trim() : _clinic.userId.trim();

  Future<void> _loadClinicDetails() async {
    final clinicId = _effectiveClinicId;
    if (clinicId.isEmpty) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
      return;
    }

    final seq = ++_loadSeq;
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }

    try {
      final res = await ApiService().fetchClinicDoctorsFiltered(
        clinicId: clinicId,
        page: 1,
        pageSize: 50,
      );
      if (!mounted || seq != _loadSeq) return;

      if (res['success'] == true) {
        final rawClinic = res['clinic'];
        ClinicModel nextClinic = _clinic;
        Map<String, dynamic> nextMeta = _rawClinicMeta;
        if (rawClinic is Map) {
          final map = Map<String, dynamic>.from(rawClinic);
          nextMeta = map;
          final parsed = ClinicModel.fromJson(map);
          // Preserve non-empty fields from widget.clinic if backend omitted any
          nextClinic = ClinicModel(
            id: parsed.id.isNotEmpty ? parsed.id : _clinic.id,
            userId: parsed.userId.isNotEmpty ? parsed.userId : _clinic.userId,
            clinicName: parsed.clinicName.isNotEmpty ? parsed.clinicName : _clinic.clinicName,
            location: parsed.location.isNotEmpty ? parsed.location : _clinic.location,
            clinicAddress: parsed.clinicAddress.isNotEmpty ? parsed.clinicAddress : _clinic.clinicAddress,
            city: parsed.city.isNotEmpty ? parsed.city : _clinic.city,
            district: parsed.district.isNotEmpty ? parsed.district : _clinic.district,
            districtId: parsed.districtId.isNotEmpty ? parsed.districtId : _clinic.districtId,
            state: parsed.state.isNotEmpty ? parsed.state : _clinic.state,
            pincode: parsed.pincode.isNotEmpty ? parsed.pincode : _clinic.pincode,
            country: parsed.country.isNotEmpty ? parsed.country : _clinic.country,
            placeId: parsed.placeId.isNotEmpty ? parsed.placeId : _clinic.placeId,
            latitude: parsed.latitude ?? _clinic.latitude,
            longitude: parsed.longitude ?? _clinic.longitude,
            associatedDoctorsCount: parsed.associatedDoctorsCount > 0
                ? parsed.associatedDoctorsCount
                : _clinic.associatedDoctorsCount,
            phone: parsed.phone.isNotEmpty ? parsed.phone : _clinic.phone,
            email: parsed.email.isNotEmpty ? parsed.email : _clinic.email,
            coverImageUrl: parsed.coverImageUrl.isNotEmpty ? parsed.coverImageUrl : _clinic.coverImageUrl,
            isFeatured: parsed.isFeatured || _clinic.isFeatured,
            featuredPlan: parsed.featuredPlan.isNotEmpty ? parsed.featuredPlan : _clinic.featuredPlan,
            rating: parsed.rating > 0 ? parsed.rating : _clinic.rating,
            reviewsCount: parsed.reviewsCount > 0 ? parsed.reviewsCount : _clinic.reviewsCount,
            verified: parsed.verified,
            verificationStatus: parsed.verificationStatus.isNotEmpty
                ? parsed.verificationStatus
                : _clinic.verificationStatus,
            services: parsed.services.isNotEmpty ? parsed.services : _clinic.services,
            departmentIds: parsed.departmentIds.isNotEmpty ? parsed.departmentIds : _clinic.departmentIds,
            pricing: parsed.pricing.isNotEmpty ? parsed.pricing : _clinic.pricing,
          );
        }

        final rawDoctors = res['doctors'] is List
            ? res['doctors'] as List
            : (res['dentists'] is List ? res['dentists'] as List : const []);
        final parsedDocs = <DoctorModel>[];
        final seenIds = <String>{};
        for (final item in rawDoctors) {
          if (item is Map) {
            try {
              final doc = DoctorModel.fromJson(Map<String, dynamic>.from(item));
              final key = doc.id.trim().isNotEmpty ? doc.id.trim() : doc.name.trim().toLowerCase();
              if (key.isNotEmpty && seenIds.add(key)) {
                parsedDocs.add(doc);
              }
            } catch (_) {}
          }
        }

        setState(() {
          _clinic = nextClinic;
          _rawClinicMeta = nextMeta;
          _doctors = parsedDocs.isNotEmpty ? parsedDocs : _mergeInitialDoctors();
          _isLoading = false;
          _loadError = null;
        });
      } else {
        setState(() {
          _isLoading = false;
          _loadError = (res['message'] ?? 'Unable to refresh clinic details.').toString();
        });
      }
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _isLoading = false;
        _loadError = 'Unable to load latest clinic details. Tap Retry to try again.';
      });
    }
  }

  Future<void> _toggleFavourite() async {
    if (_isTogglingFavourite) return;
    setState(() => _isTogglingFavourite = true);
    try {
      final wasFav = _service.isClinicFavourite(_effectiveClinicId);
      if (wasFav) {
        final ok = await _service.removeClinicFromMyFavourites(_clinic);
        if (!mounted) return;
        _showToast(
          ok
              ? '${_clinic.clinicName} removed from Favourite Clinics.'
              : 'Unable to remove from Favourite Clinics. Please try again.',
          isError: !ok,
        );
      } else {
        final ok = await _service.addClinicToMyFavourites(_clinic);
        if (!mounted) return;
        _showToast(
          ok
              ? '${_clinic.clinicName} added to Favourite Clinics.'
              : 'Unable to add to Favourite Clinics. Please try again.',
          isError: !ok,
        );
      }
    } finally {
      if (mounted) setState(() => _isTogglingFavourite = false);
    }
  }

  Future<void> _shareClinicDetails() async {
    final name = _clinic.clinicName.trim().isNotEmpty ? _clinic.clinicName.trim() : 'GS Health Clinic';
    final lines = <String>[
      name,
      if (_clinic.displayAddress.isNotEmpty) 'Address: ${_clinic.displayAddress}',
      if (_clinic.cityStatePincode.isNotEmpty) 'Location: ${_clinic.cityStatePincode}',
      if (_clinic.phone.trim().isNotEmpty) 'Contact: ${_clinic.phone.trim()}',
    ];
    final mapUri = ClinicDirectionsHelper.buildDirectionsUri(
      latitude: _clinic.latitude,
      longitude: _clinic.longitude,
      clinicName: _clinic.clinicName,
      clinicAddress: _clinic.displayAddress,
      city: _clinic.city,
      state: _clinic.state,
      pincode: _clinic.pincode,
    );
    if (mapUri != null) {
      lines.add('Directions: $mapUri');
    }
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    _showToast('Clinic details copied to clipboard.');
  }

  Future<void> _callClinic() async {
    final phone = _clinic.phone.trim();
    if (phone.isEmpty) {
      _showToast('Clinic contact number is not available.', isError: true);
      return;
    }
    final sanitized = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri(scheme: 'tel', path: sanitized);
    try {
      final launched = await launchUrl(uri);
      if (!launched && mounted) {
        _showToast('Could not open dialer for $phone.', isError: true);
      }
    } catch (_) {
      if (mounted) {
        _showToast('Could not open dialer for $phone.', isError: true);
      }
    }
  }

  Future<void> _openDirections() async {
    final launched = await ClinicDirectionsHelper.launchDirections(
      context: context,
      latitude: _clinic.latitude,
      longitude: _clinic.longitude,
      mapsUrl: _clinic.mapsUrl,
      placeId: _clinic.placeId,
      clinicName: _clinic.clinicName,
      clinicAddress: _clinic.displayAddress,
      city: _clinic.city,
      state: _clinic.state,
      pincode: _clinic.pincode,
    );
    if (!launched && mounted) {
      _showToast('Directions are not available for this clinic yet.', isError: true);
    }
  }

  Future<void> _openGoogleMaps() async {
    final launched = await ClinicDirectionsHelper.launchGoogleMaps(
      context: context,
      latitude: _clinic.latitude,
      longitude: _clinic.longitude,
      mapsUrl: _clinic.mapsUrl,
      placeId: _clinic.placeId,
      clinicName: _clinic.clinicName,
      clinicAddress: _clinic.displayAddress,
      city: _clinic.city,
      state: _clinic.state,
      pincode: _clinic.pincode,
    );
    if (!launched && mounted) {
      _showToast('Map location is not available for this clinic yet.', isError: true);
    }
  }

  void _openBookAppointment() {
    BookVisitFlowDialog.show(
      context,
      preselectedClinic: _clinic,
      onBookingSuccess: () {
        _service.syncAppointmentsFromApi();
        _service.syncNotificationsFromApi(role: 'Patient');
      },
    );
  }

  void _openReferFriend() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReferAFriendScreen(preselectedClinic: _clinic),
      ),
    );
  }

  void _openDoctorProfile(DoctorModel doctor) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DoctorProfileScreen(doctor: doctor),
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

  String _readMetaString(List<String> keys) {
    for (final k in keys) {
      final v = _rawClinicMeta[k];
      if (v != null && v.toString().trim().isNotEmpty && v.toString().trim().toLowerCase() != 'null') {
        return v.toString().trim();
      }
    }
    return '';
  }

  List<String> _readMetaStringList(List<String> keys) {
    for (final k in keys) {
      final v = _rawClinicMeta[k];
      if (v is List) {
        final items = v
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty && e.toLowerCase() != 'null')
            .toSet()
            .toList();
        if (items.isNotEmpty) return items;
      } else if (v is String && v.trim().isNotEmpty) {
        final items = v
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList();
        if (items.isNotEmpty) return items;
      }
    }
    return const [];
  }

  List<String> get _derivedSpecialties {
    final seen = <String>{};
    final out = <String>[];
    for (final s in _readMetaStringList(['specialties', 'specializations'])) {
      if (seen.add(s.toLowerCase())) out.add(s);
    }
    for (final d in _doctors) {
      final sp = d.specialty.trim();
      if (sp.isNotEmpty && seen.add(sp.toLowerCase())) {
        out.add(sp);
      }
    }
    return out;
  }

  List<String> get _derivedConsultationTypes {
    final fromMeta = _readMetaStringList(['consultation_types', 'consultationTypes']);
    if (fromMeta.isNotEmpty) return fromMeta;
    final types = <String>[];
    final hasInPerson = _doctors.any((d) => d.inPersonConsultationEnabled);
    final hasOnline = _doctors.any((d) => d.onlineConsultationEnabled);
    if (hasInPerson) types.add('In-Person Visit');
    if (hasOnline) types.add('Online Video / Audio');
    return types;
  }

  @override
  Widget build(BuildContext context) {
    final isFav = _service.isClinicFavourite(_effectiveClinicId);
    final clinicName =
        _clinic.clinicName.trim().isNotEmpty ? _clinic.clinicName.trim() : 'Clinic Profile';
    final hasCoords = ClinicDirectionsHelper.hasValidCoordinates(
      _clinic.latitude,
      _clinic.longitude,
    );
    final hasAddress = _clinic.displayAddress.isNotEmpty || _clinic.cityStatePincode.isNotEmpty;
    final hasPhone = _clinic.phone.trim().isNotEmpty;

    return Scaffold(
      key: const Key('patient_clinic_profile_screen'),
      backgroundColor: const Color(0xFFF4F6FA),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.gsNavy,
        elevation: 0,
        surfaceTintColor: Colors.white,
        title: Text(
          clinicName,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: AppTheme.gsNavy,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            key: const Key('clinic_profile_favourite_btn'),
            tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
            onPressed: _isTogglingFavourite ? null : _toggleFavourite,
            icon: _isTogglingFavourite
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsNavy),
                  )
                : Icon(
                    isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    color: isFav ? AppTheme.gsRed : AppTheme.gsNavy,
                  ),
          ),
          IconButton(
            key: const Key('clinic_profile_share_btn'),
            tooltip: 'Share Clinic Details',
            onPressed: _shareClinicDetails,
            icon: const Icon(Icons.share_outlined, color: AppTheme.gsNavy),
          ),
          IconButton(
            key: const Key('clinic_profile_refresh_btn'),
            tooltip: 'Refresh',
            onPressed: _loadClinicDetails,
            icon: const Icon(Icons.refresh_rounded, color: AppTheme.gsNavy),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: const Color(0xFFE2E8F0)),
        ),
      ),
      body: RefreshIndicator(
        color: AppTheme.gsNavy,
        onRefresh: _loadClinicDetails,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeaderCard(clinicName),
              const SizedBox(height: 12),
              _buildQuickActionsRow(hasPhone: hasPhone, hasMap: hasCoords || hasAddress),
              const SizedBox(height: 14),
              _buildClinicInfoSection(),
              if (hasCoords || hasAddress) ...[
                const SizedBox(height: 14),
                _buildLocationAndMapSection(hasCoords: hasCoords),
              ],
              if (_hasAboutSectionContent()) ...[
                const SizedBox(height: 14),
                _buildAboutClinicSection(),
              ],
              const SizedBox(height: 14),
              _buildAssociatedDoctorsSection(),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _buildBottomBar(),
    );
  }

  Widget _buildHeaderCard(String clinicName) {
    final isVerified = _clinic.verified ||
        _clinic.verificationStatus.toUpperCase() == 'VERIFIED' ||
        _clinic.verificationStatus.toUpperCase() == 'APPROVED';
    final statusLabel = isVerified
        ? 'Verified Clinic'
        : (_clinic.verificationStatus.trim().isNotEmpty
            ? _clinic.verificationStatus.replaceAll('_', ' ')
            : 'Registered Clinic');
    final locationSubtitle = [
      if (_clinic.cityAndDistrict.isNotEmpty) _clinic.cityAndDistrict,
      if (_clinic.pincode.trim().isNotEmpty && !_clinic.cityAndDistrict.contains(_clinic.pincode.trim()))
        _clinic.pincode.trim(),
    ].join(' · ');

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: AppTheme.gsNavy.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildClinicLogo(size: 68),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  clinicName,
                  key: const Key('clinic_profile_title'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.gsNavy,
                    height: 1.25,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (locationSubtitle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined, size: 15, color: Color(0xFF64748B)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          locationSubtitle,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: isVerified
                            ? const Color(0xFFECFDF5)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isVerified
                              ? const Color(0xFFA7F3D0)
                              : const Color(0xFFCBD5E1),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isVerified ? Icons.verified_rounded : Icons.info_outline_rounded,
                            size: 14,
                            color: isVerified ? const Color(0xFF059669) : const Color(0xFF475569),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: isVerified ? const Color(0xFF047857) : const Color(0xFF475569),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_clinic.reviewsCount > 0 && _clinic.rating > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.star_rounded, size: 14, color: Color(0xFFD97706)),
                            const SizedBox(width: 3),
                            Text(
                              '${_clinic.rating.toStringAsFixed(1)} (${_clinic.reviewsCount})',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF92400E),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_doctors.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTheme.gsNavy.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '${_doctors.length} ${_doctors.length == 1 ? 'Doctor' : 'Doctors'}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsRow({required bool hasPhone, required bool hasMap}) {
    final isFav = _service.isClinicFavourite(_effectiveClinicId);
    return Row(
      children: [
        if (hasPhone) ...[
          Expanded(
            child: _quickActionTile(
              key: const Key('clinic_profile_call_btn'),
              icon: Icons.call_rounded,
              label: 'Call Clinic',
              onTap: _callClinic,
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (hasMap) ...[
          Expanded(
            child: _quickActionTile(
              key: const Key('clinic_profile_directions_btn'),
              icon: Icons.directions_rounded,
              label: 'Directions',
              onTap: _openDirections,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: _quickActionTile(
            key: const Key('clinic_profile_quick_fav_btn'),
            icon: isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            label: isFav ? 'Saved' : 'Favourite',
            iconColor: isFav ? AppTheme.gsRed : AppTheme.gsNavy,
            onTap: _toggleFavourite,
          ),
        ),
      ],
    );
  }

  Widget _quickActionTile({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color iconColor = AppTheme.gsNavy,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: iconColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy,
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

  Widget _buildClinicInfoSection() {
    final areaLocality = _readMetaString(['area_locality', 'areaLocality', 'area', 'locality']);
    final regNumber = _readMetaString(['registration_number', 'registrationNumber', 'license_number', 'licenseNumber']);
    final rows = <Widget>[];

    void addRow(IconData icon, String label, String value, {Key? valueKey, VoidCallback? onTap}) {
      final clean = value.trim();
      if (clean.isEmpty) return;
      rows.add(
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 17, color: AppTheme.gsNavy),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        clean,
                        key: valueKey,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: onTap != null ? AppTheme.gsNavy : const Color(0xFF1E293B),
                          decoration: onTap != null ? TextDecoration.underline : TextDecoration.none,
                        ),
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

    addRow(Icons.phone_outlined, 'Contact Number', _clinic.phone, onTap: _callClinic);
    addRow(Icons.email_outlined, 'Email Address', _clinic.email);
    addRow(Icons.badge_outlined, 'Registration Number', regNumber);
    addRow(Icons.location_on_outlined, 'Complete Address', _clinic.displayAddress);
    addRow(Icons.map_outlined, 'Area / Locality', areaLocality);
    addRow(Icons.location_city_outlined, 'City', _clinic.city);
    addRow(Icons.account_balance_outlined, 'District', _clinic.district);
    addRow(Icons.public_outlined, 'State', _clinic.state);
    addRow(
      Icons.pin_drop_outlined,
      'Pincode',
      _clinic.pincode,
      valueKey: Key('clinic_profile_pincode_${_clinic.id}'),
    );

    if (rows.isEmpty) return const SizedBox.shrink();

    return _sectionCard(
      title: 'Clinic Information',
      icon: Icons.local_hospital_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
  }

  Widget _buildLocationAndMapSection({required bool hasCoords}) {
    final fullAddress = [
      if (_clinic.displayAddress.isNotEmpty) _clinic.displayAddress,
      if (_clinic.cityStatePincode.isNotEmpty &&
          !_clinic.displayAddress.toLowerCase().contains(_clinic.pincode.trim().toLowerCase()))
        _clinic.cityStatePincode,
    ].join(', ');

    return _sectionCard(
      title: 'Location & Directions',
      icon: Icons.map_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_clinic.hasMapsLink || hasCoords)
            OsmLocationPreviewCard(
              latitude: _clinic.latitude,
              longitude: _clinic.longitude,
              mapsUrl: _clinic.mapsUrl,
              title: _clinic.clinicName.trim().isNotEmpty ? _clinic.clinicName.trim() : 'Clinic Location',
              subtitle: fullAddress,
              onOpenDirections: _openDirections,
              onOpenGoogleMaps: _openGoogleMaps,
              mapHeight: 168,
            )
          else
            Container(
              key: const Key('clinic_profile_address_map_card'),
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
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.gsNavy.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.location_on_rounded, size: 20, color: AppTheme.gsNavy),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Registered Clinic Address',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              fullAddress.isNotEmpty ? fullAddress : _clinic.clinicName,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          key: const Key('clinic_profile_open_directions_btn'),
                          onPressed: _openDirections,
                          icon: const Icon(Icons.directions_rounded, size: 16),
                          label: const Text('Get Directions', style: TextStyle(fontWeight: FontWeight.w700)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('clinic_profile_open_maps_btn'),
                          onPressed: _openGoogleMaps,
                          icon: const Icon(Icons.map_outlined, size: 16),
                          label: const Text('Google Maps', style: TextStyle(fontWeight: FontWeight.w700)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.gsNavy,
                            side: const BorderSide(color: AppTheme.gsNavy),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  bool _hasAboutSectionContent() {
    final about = _readMetaString(['about', 'description', 'bio', 'clinic_description']);
    final workingHours = _readMetaString(['working_hours', 'workingHours', 'timings', 'opening_hours']);
    final availableDays = _readMetaStringList(['available_days', 'availableDays', 'working_days']);
    final facilities = _readMetaStringList(['facilities', 'amenities']);
    return about.isNotEmpty ||
        workingHours.isNotEmpty ||
        availableDays.isNotEmpty ||
        facilities.isNotEmpty ||
        _clinic.services.isNotEmpty ||
        _derivedSpecialties.isNotEmpty ||
        _derivedConsultationTypes.isNotEmpty;
  }

  Widget _buildAboutClinicSection() {
    final about = _readMetaString(['about', 'description', 'bio', 'clinic_description']);
    final workingHours = _readMetaString(['working_hours', 'workingHours', 'timings', 'opening_hours']);
    final availableDays = _readMetaStringList(['available_days', 'availableDays', 'working_days']);
    final facilities = _readMetaStringList(['facilities', 'amenities']);
    final specialties = _derivedSpecialties;
    final consultTypes = _derivedConsultationTypes;

    return _sectionCard(
      title: 'About the Clinic',
      icon: Icons.info_outline_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (about.isNotEmpty) ...[
            Text(
              about,
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: Color(0xFF334155),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (specialties.isNotEmpty) ...[
            _subLabel('Specialties'),
            const SizedBox(height: 6),
            _chipWrap(specialties),
            const SizedBox(height: 12),
          ],
          if (_clinic.services.isNotEmpty) ...[
            _subLabel('Available Services & Departments'),
            const SizedBox(height: 6),
            _chipWrap(_clinic.services),
            const SizedBox(height: 12),
          ],
          if (facilities.isNotEmpty) ...[
            _subLabel('Facilities'),
            const SizedBox(height: 6),
            _chipWrap(facilities),
            const SizedBox(height: 12),
          ],
          if (consultTypes.isNotEmpty) ...[
            _subLabel('Consultation Types'),
            const SizedBox(height: 6),
            _chipWrap(consultTypes),
            const SizedBox(height: 12),
          ],
          if (workingHours.isNotEmpty) ...[
            _subLabel('Working Hours'),
            const SizedBox(height: 4),
            Text(
              workingHours,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
            ),
            const SizedBox(height: 10),
          ],
          if (availableDays.isNotEmpty) ...[
            _subLabel('Available Days'),
            const SizedBox(height: 6),
            _chipWrap(availableDays),
          ],
        ],
      ),
    );
  }

  Widget _buildAssociatedDoctorsSection() {
    return _sectionCard(
      title: 'Doctors at this Clinic',
      icon: Icons.medical_services_outlined,
      trailing: _doctors.isNotEmpty
          ? Text(
              '${_doctors.length}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppTheme.gsNavy,
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isLoading && _doctors.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: CircularProgressIndicator(color: AppTheme.gsNavy, strokeWidth: 2.5),
              ),
            )
          else if (_loadError != null && _doctors.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Column(
                children: [
                  Text(
                    _loadError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13, color: Color(0xFF991B1B)),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _loadClinicDetails,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      side: const BorderSide(color: AppTheme.gsNavy),
                    ),
                  ),
                ],
              ),
            )
          else if (_doctors.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Column(
                children: [
                  Icon(Icons.person_search_rounded, size: 28, color: Color(0xFF94A3B8)),
                  SizedBox(height: 6),
                  Text(
                    'No doctors are currently listed for this clinic.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            )
          else ...[
            if (_loadError != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFD97706)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _loadError!,
                        style: const TextStyle(fontSize: 12, color: Color(0xFF92400E)),
                      ),
                    ),
                    TextButton(
                      onPressed: _loadClinicDetails,
                      child: const Text('Retry', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
            ],
            ..._doctors.map(_buildDoctorCard),
          ],
        ],
      ),
    );
  }

  Widget _buildDoctorCard(DoctorModel doc) {
    final isVerified = doc.verified ||
        doc.verificationStatus.toUpperCase() == 'VERIFIED' ||
        doc.verificationStatus.toUpperCase() == 'APPROVED';
    final isAvailable = doc.status.toLowerCase() != 'unavailable' &&
        doc.status.toLowerCase() != 'inactive';
    final imageUrl = (doc.profileImageUrl ?? '').trim();

    return Container(
      key: Key('clinic_profile_doctor_card_${doc.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: InkWell(
        onTap: () => _openDoctorProfile(doc),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: imageUrl.isNotEmpty
                    ? GsCachedNetworkImage(
                        imageUrl: imageUrl,
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                        errorWidget: _doctorInitialsAvatar(doc.name),
                      )
                    : _doctorInitialsAvatar(doc.name),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      doc.name.isNotEmpty ? doc.name : 'Doctor',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (doc.specialty.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        doc.specialty.trim(),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (doc.qualification.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        doc.qualification.trim(),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (isVerified)
                          _miniBadge(
                            label: 'Verified',
                            bg: const Color(0xFFECFDF5),
                            fg: const Color(0xFF047857),
                          ),
                        _miniBadge(
                          label: isAvailable ? 'Available' : 'Unavailable',
                          bg: isAvailable ? const Color(0xFFEFF6FF) : const Color(0xFFF1F5F9),
                          fg: isAvailable ? AppTheme.gsNavy : const Color(0xFF64748B),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    key: Key('clinic_profile_view_doctor_${doc.id}'),
                    onPressed: () => _openDoctorProfile(doc),
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.08),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text(
                      'View',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _doctorInitialsAvatar(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    final initials = parts.isEmpty
        ? 'DR'
        : (parts.length == 1
            ? parts.first.substring(0, parts.first.length >= 2 ? 2 : 1)
            : '${parts.first[0]}${parts.last[0]}').toUpperCase();
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: AppTheme.gsNavy.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Text(
        initials,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: AppTheme.gsNavy,
        ),
      ),
    );
  }

  Widget _buildClinicLogo({double size = 64}) {
    final url = _clinic.coverImageUrl.trim();
    if (url.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: GsCachedNetworkImage(
          imageUrl: url,
          width: size,
          height: size,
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
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.14)),
      ),
      child: Icon(
        Icons.local_hospital_rounded,
        color: AppTheme.gsNavy,
        size: size * 0.48,
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required Widget child,
    Widget? trailing,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: AppTheme.gsNavy),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.gsNavy,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _subLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: Color(0xFF64748B),
      ),
    );
  }

  Widget _chipWrap(List<String> items) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: items
          .map(
            (item) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Text(
                item,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1E293B),
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _miniBadge({
    required String label,
    required Color bg,
    required Color fg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  key: Key('clinic_profile_book_btn_${_clinic.id}'),
                  onPressed: _openBookAppointment,
                  icon: const Icon(Icons.calendar_month_rounded, size: 17),
                  label: const Text(
                    'Book Appointment',
                    style: TextStyle(fontWeight: FontWeight.w800),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  key: const Key('clinic_profile_refer_btn'),
                  onPressed: _openReferFriend,
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                  label: const Text(
                    'Refer Friend',
                    style: TextStyle(fontWeight: FontWeight.w800),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: AppTheme.gsNavy, width: 1.4),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
