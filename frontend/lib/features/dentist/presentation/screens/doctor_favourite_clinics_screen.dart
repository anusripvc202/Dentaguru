import 'package:flutter/material.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../patient/presentation/screens/doctor_profile_screen.dart' as public_profile;

/// GS HEALTH – Doctor Dashboard: My Favourite Clinics Screen
///
/// Follows the Patient Dashboard's Favorite Clinics UI/UX pattern with strict
/// doctor-account isolation and doctor-appropriate actions ONLY:
/// - View Favourite Clinics & Explore/Search all verified clinics
/// - Add / Remove Favourite Clinics (persisted per logged-in doctor account)
/// - View Clinic Details (clinic info, address, contact, services, associated doctors)
/// - Refer Patient (routes into existing Doctor Dashboard Clinic Referral workflow)
///
/// STRICTLY excludes Book Appointment anywhere in cards or details sheets.
class DoctorFavouriteClinicsScreen extends StatefulWidget {
  final ValueChanged<ClinicModel>? onReferPatientToClinic;
  final ValueChanged<DoctorModel>? onReferPatientToDoctor;

  const DoctorFavouriteClinicsScreen({
    super.key,
    this.onReferPatientToClinic,
    this.onReferPatientToDoctor,
  });

  @override
  State<DoctorFavouriteClinicsScreen> createState() => _DoctorFavouriteClinicsScreenState();
}

class _DoctorFavouriteClinicsScreenState extends State<DoctorFavouriteClinicsScreen> {
  final PatientProblemService _service = PatientProblemService();
  final TextEditingController _searchController = TextEditingController();

  int _activeTab = 0; // 0 = Favourite Clinics, 1 = Explore Clinics
  String _searchQuery = '';
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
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
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _refreshData() async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    try {
      await Future.wait([
        _service.syncClinicsFromApi(),
        _service.syncDoctorFavouriteClinicsFromApi(),
        if (_service.allDoctors.isEmpty) _service.syncDoctorsFromApi(),
      ]);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _handleToggleFavourite(ClinicModel clinic) async {
    final clinicKey = clinic.id.isNotEmpty ? clinic.id : clinic.userId;
    final wasFav = _service.isDoctorFavouriteClinic(clinicKey);
    final ok = await _service.toggleDoctorFavouriteClinic(clinic);
    if (!mounted) return;
    _showToast(
      ok
          ? (wasFav
              ? 'Removed ${clinic.clinicName} from My Favourite Clinics.'
              : 'Added ${clinic.clinicName} to My Favourite Clinics.')
          : (_service.lastDoctorFavouriteClinicActionError ??
              'Could not update My Favourite Clinics. Please try again.'),
      isError: !ok,
    );
  }

  void _handleReferPatientToClinic(ClinicModel clinic) {
    if (widget.onReferPatientToClinic != null) {
      widget.onReferPatientToClinic!(clinic);
      return;
    }
    Navigator.of(context).pop(clinic);
  }

  void _openDoctorProfile(DoctorModel doc) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (profileCtx) => public_profile.DoctorProfileScreen(
          doctor: doc,
          isDoctorView: true,
          onDoctorReferPatient: widget.onReferPatientToDoctor != null
              ? () {
                  Navigator.of(profileCtx).pop();
                  widget.onReferPatientToDoctor!(doc);
                }
              : null,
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

  Widget _buildClinicLogo(ClinicModel clinic, {double size = 54}) {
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
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final clinicKey = clinic.id.isNotEmpty ? clinic.id : clinic.userId;
            final isFav = _service.isDoctorFavouriteClinic(clinicKey);
            final doctors = _service.getDoctorsForClinic(clinic);
            final address = clinic.displayAddress;
            final cityDistrict = clinic.cityAndDistrict;
            final phone = clinic.phone.trim();

            return DraggableScrollableSheet(
              initialChildSize: 0.72,
              minChildSize: 0.45,
              maxChildSize: 0.92,
              expand: false,
              builder: (_, scrollController) {
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Container(
                      key: Key('doctor_clinic_details_sheet_${clinic.id}'),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                      ),
                      child: Column(
                        children: [
                          const SizedBox(height: 10),
                          Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: const Color(0xFFCBD5E1),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          Expanded(
                            child: ListView(
                              controller: scrollController,
                              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                              children: [
                                // Header: Logo + Name + Heart Toggle
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildClinicLogo(clinic, size: 62),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            clinic.clinicName.isNotEmpty ? clinic.clinicName : 'Clinic',
                                            style: const TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.textDark,
                                            ),
                                          ),
                                          if (cityDistrict.isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Row(
                                              children: [
                                                const Icon(
                                                  Icons.location_city_outlined,
                                                  size: 14,
                                                  color: AppTheme.gsNavy,
                                                ),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                  child: Text(
                                                    cityDistrict,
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
                                    IconButton(
                                      key: Key('doctor_clinic_details_heart_${clinic.id}'),
                                      tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
                                      onPressed: () async {
                                        await _handleToggleFavourite(clinic);
                                        if (ctx.mounted) setSheetState(() {});
                                      },
                                      icon: Icon(
                                        isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                        color: isFav ? AppTheme.gsRed : const Color(0xFF94A3B8),
                                        size: 24,
                                      ),
                                    ),
                                  ],
                                ),

                                const SizedBox(height: 16),
                                const Divider(height: 1, color: Color(0xFFE2E8F0)),
                                const SizedBox(height: 16),

                                if (address.isNotEmpty) ...[
                                  _buildDetailRow(
                                    icon: Icons.location_on_outlined,
                                    label: 'Address',
                                    value: address,
                                  ),
                                  const SizedBox(height: 12),
                                ],

                                if (phone.isNotEmpty) ...[
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      const Icon(Icons.phone_outlined, size: 17, color: AppTheme.gsNavy),
                                      const SizedBox(width: 10),
                                      const Text(
                                        'Clinic Contact: ',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                      Expanded(
                                        child: SingleLinePhoneText(
                                          phone,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.textDark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                ],

                                if (clinic.services.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Departments & Services',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.textDark,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: clinic.services
                                        .where((s) => s.trim().isNotEmpty)
                                        .map(
                                          (s) => Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                            decoration: BoxDecoration(
                                              color: AppTheme.gsNavy.withValues(alpha: 0.07),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              s.trim(),
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: AppTheme.gsNavy,
                                              ),
                                            ),
                                          ),
                                        )
                                        .toList(),
                                  ),
                                  const SizedBox(height: 16),
                                ],

                                // Associated Doctors
                                Text(
                                  'Associated Doctors (${doctors.length})',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.textDark,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (doctors.isEmpty)
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: const Text(
                                      'No doctors are listed under this clinic yet.',
                                      style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                                    ),
                                  )
                                else
                                  ...doctors.map(
                                    (doc) => InkWell(
                                      onTap: () {
                                        Navigator.of(sheetCtx).pop();
                                        _openDoctorProfile(doc);
                                      },
                                      borderRadius: BorderRadius.circular(12),
                                      child: Container(
                                        margin: const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF8FAFC),
                                          borderRadius: BorderRadius.circular(12),
                                          border: Border.all(color: const Color(0xFFE2E8F0)),
                                        ),
                                        child: Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 18,
                                              backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.1),
                                              child: const Icon(
                                                Icons.person_rounded,
                                                size: 18,
                                                color: AppTheme.gsNavy,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    doc.displayFullName,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: AppTheme.textDark,
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                  if (doc.specialty.trim().isNotEmpty)
                                                    Text(
                                                      doc.specialty.trim(),
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color: Color(0xFF64748B),
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                ],
                                              ),
                                            ),
                                            const Icon(
                                              Icons.chevron_right_rounded,
                                              size: 18,
                                              color: Color(0xFF64748B),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),

                                const SizedBox(height: 18),

                                // Primary Doctor Action: Refer Patient to Clinic (NO Book Appointment)
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    key: Key('doctor_clinic_details_refer_btn_${clinic.id}'),
                                    onPressed: () {
                                      Navigator.of(sheetCtx).pop();
                                      _handleReferPatientToClinic(clinic);
                                    },
                                    icon: const Icon(Icons.share_outlined, size: 17),
                                    label: const Text(
                                      'Refer Patient to Clinic',
                                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.gsNavy,
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(vertical: 13),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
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
              },
            );
          },
        );
      },
    );
  }

  Widget _buildDetailRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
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
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppTheme.textDark,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildClinicCard(ClinicModel clinic) {
    final clinicKey = clinic.id.isNotEmpty ? clinic.id : clinic.userId;
    final isFav = _service.isDoctorFavouriteClinic(clinicKey);
    final doctors = _service.getDoctorsForClinic(clinic);
    final address = clinic.displayAddress;
    final cityDistrict = clinic.cityAndDistrict;
    final phone = clinic.phone.trim();

    return Container(
      key: Key('doctor_favourite_clinic_card_${clinic.id}'),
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
                key: Key('doctor_clinic_fav_heart_${clinic.id}'),
                tooltip: isFav ? 'Remove from Favourites' : 'Add to Favourites',
                onPressed: () => _handleToggleFavourite(clinic),
                icon: Icon(
                  isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: isFav ? AppTheme.gsRed : const Color(0xFF94A3B8),
                  size: 23,
                ),
              ),
            ],
          ),

          if (address.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(Icons.location_on_outlined, size: 15, color: Color(0xFF64748B)),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    address,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.35),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],

          if (phone.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.phone_outlined, size: 15, color: Color(0xFF64748B)),
                const SizedBox(width: 6),
                Expanded(
                  child: SingleLinePhoneText(
                    phone,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF334155),
                    ),
                  ),
                ),
              ],
            ),
          ],

          if (doctors.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.medical_services_outlined, size: 15, color: AppTheme.gsNavy),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      ...doctors.take(3).map(
                            (d) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                d.displayFullName,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textDark,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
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

          // Doctor-scoped action buttons ONLY: View Clinic Details + Refer Patient (NO Book Appointment)
          Row(
            key: Key('doctor_fav_clinic_actions_row_${clinic.id}'),
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  key: Key('doctor_fav_clinic_view_details_${clinic.id}'),
                  onPressed: () => _openClinicDetailsSheet(clinic),
                  icon: const Icon(Icons.visibility_outlined, size: 15),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'View Clinic Details',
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
                  key: Key('doctor_fav_clinic_refer_patient_${clinic.id}'),
                  onPressed: () => _handleReferPatientToClinic(clinic),
                  icon: const Icon(Icons.share_outlined, size: 15),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Refer Patient',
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
    );
  }

  Widget _buildEmptyState() {
    final isFavTab = _activeTab == 0;
    final hasSearch = _searchQuery.trim().isNotEmpty;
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
              hasSearch
                  ? 'No matching clinics found'
                  : (isFavTab ? 'No Favourite Clinics Yet' : 'No Clinics Available'),
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppTheme.textDark,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              hasSearch
                  ? 'Try adjusting your search keywords or clear the filter.'
                  : (isFavTab
                      ? 'Save partner clinics to view details quickly and refer patients seamlessly.'
                      : 'Pull down to refresh the clinic directory.'),
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF64748B),
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            if (isFavTab && !hasSearch) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                key: const Key('doctor_fav_clinics_explore_cta'),
                onPressed: () => setState(() => _activeTab = 1),
                icon: const Icon(Icons.search_rounded, size: 18),
                label: const Text('Explore Clinics'),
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

  Widget _buildErrorState(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 48),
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
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _refreshData,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Retry'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final favClinics = _service.doctorFavouriteClinics;
    final allClinics = _service.allClinics;
    final displayed = _filterClinics(_activeTab == 0 ? favClinics : allClinics);
    final isLoading =
        _activeTab == 0 && _service.isLoadingDoctorFavouriteClinics && favClinics.isEmpty;
    final errorMsg = _activeTab == 0 ? _service.doctorFavouriteClinicsError : null;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.textDark,
        elevation: 0,
        surfaceTintColor: Colors.white,
        leading: IconButton(
          key: const Key('doctor_fav_clinics_back_btn'),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: AppTheme.textDark),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          children: [
            const Flexible(
              child: Text(
                'My Favourite Clinics',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (favClinics.isNotEmpty) ...[
              const SizedBox(width: 8),
              Container(
                key: const Key('doctor_fav_clinics_count_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${favClinics.length}',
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
          IconButton(
            tooltip: 'Refresh',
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
                                key: const Key('doctor_clinics_tab_favourites'),
                                onTap: () => setState(() => _activeTab = 0),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                  decoration: BoxDecoration(
                                    color: _activeTab == 0 ? AppTheme.gsNavy : Colors.transparent,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    'Favourite Clinics (${favClinics.length})',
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
                                key: const Key('doctor_clinics_tab_all'),
                                onTap: () => setState(() => _activeTab = 1),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                  decoration: BoxDecoration(
                                    color: _activeTab == 1 ? AppTheme.gsNavy : Colors.transparent,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    'Explore Clinics (${allClinics.length})',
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
                        key: const Key('doctor_fav_clinics_search_input'),
                        controller: _searchController,
                        onChanged: (v) => setState(() => _searchQuery = v),
                        decoration: InputDecoration(
                          hintText: 'Search clinics by name, city, pincode, or doctor...',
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
                    color: AppTheme.gsNavy,
                    onRefresh: _refreshData,
                    child: isLoading
                        ? const Center(child: CircularProgressIndicator(color: AppTheme.gsNavy))
                        : (errorMsg != null && favClinics.isEmpty)
                            ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: [_buildErrorState(errorMsg)],
                              )
                            : displayed.isEmpty
                                ? ListView(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    children: [_buildEmptyState()],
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
  }
}
