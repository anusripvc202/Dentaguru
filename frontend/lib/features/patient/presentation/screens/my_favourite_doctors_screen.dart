import 'package:flutter/material.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';

import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../widgets/book_visit_flow_dialog.dart';
import '../widgets/favourite_doctor_refer_dialog.dart';
import 'doctor_profile_screen.dart';
import 'find_doctors_screen.dart';

/// Dedicated "My Favourite Doctors" page navigated to from the Patient Dashboard
/// summary box. Displays all saved favourite doctors vertically (one card below
/// another) with zero horizontal scrolling, preserving existing card styling,
/// contact privacy rules, and Book Visit / Refer a Friend actions.
class MyFavouriteDoctorsScreen extends StatefulWidget {
  final void Function(BuildContext context, DoctorModel doctor)? onBookVisit;
  final void Function(BuildContext context, DoctorModel doctor)? onReferFriend;

  const MyFavouriteDoctorsScreen({
    super.key,
    this.onBookVisit,
    this.onReferFriend,
  });

  @override
  State<MyFavouriteDoctorsScreen> createState() =>
      _MyFavouriteDoctorsScreenState();
}

class _MyFavouriteDoctorsScreenState extends State<MyFavouriteDoctorsScreen> {
  final PatientProblemService _patientService = PatientProblemService();

  @override
  void initState() {
    super.initState();
    _patientService.addListener(_onServiceChanged);
    _patientService.syncMyDoctorsFromApi();
  }

  @override
  void dispose() {
    _patientService.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _handleRefresh() async {
    await _patientService.syncMyDoctorsFromApi();
  }

  void _handleBookVisit(BuildContext context, DoctorModel doc) {
    if (widget.onBookVisit != null) {
      widget.onBookVisit!(context, doc);
      return;
    }
    final String preferredMode =
        (!doc.inPersonConsultationEnabled && doc.onlineConsultationEnabled)
            ? 'Online'
            : 'In-Person';
    BookVisitFlowDialog.show(
      context,
      preselectedDoctor: doc,
      initialConsultationMode: preferredMode,
      onBookingSuccess: () {
        _patientService.syncAppointmentsFromApi();
        _patientService.syncNotificationsFromApi(role: 'Patient');
      },
    );
  }

  void _handleReferFriend(BuildContext context, DoctorModel doc) {
    if (widget.onReferFriend != null) {
      widget.onReferFriend!(context, doc);
      return;
    }
    FavouriteDoctorReferDialog.show(
      context,
      favouriteDoctor: doc,
      onReferralSubmitted: () {
        _patientService.syncReferralsFromApi();
        _patientService.syncNotificationsFromApi(role: 'Patient');
        if (mounted) setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PatientLocaleService();
    final myDocs = _patientService.myDoctors;
    final favCount = myDocs.length;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          key: const Key('my_fav_doctors_back_btn'),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 18,
            color: AppTheme.textDark,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                l10n.t('my_favourite_doctors'),
                style: const TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textDark,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              key: const Key('my_fav_doctors_page_count_badge'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: favCount > 0
                    ? AppTheme.gsRed.withValues(alpha: 0.1)
                    : AppTheme.gsNavy.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '$favCount',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: favCount > 0 ? AppTheme.gsRed : AppTheme.gsNavy,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            key: const Key('my_fav_doctors_find_btn'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const FindDoctorsScreen(),
                ),
              );
            },
            icon: const Icon(Icons.search_rounded, size: 16),
            label: const Text(
              'Find',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.gsNavy,
              padding: const EdgeInsets.symmetric(horizontal: 10),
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
          child: myDocs.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.all(20),
                  children: [
                    Container(
                      key: const Key('my_fav_doctors_empty_state'),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 32,
                      ),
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
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: AppTheme.gsRed.withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.favorite_outline_rounded,
                              color: AppTheme.gsRed,
                              size: 28,
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'No Favourite Doctors Yet',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textDark,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Tap ❤️ on a doctor\'s profile to save them here for quick visits and referrals.',
                            style: TextStyle(
                              fontSize: 13,
                              color: Color(0xFF64748B),
                              height: 1.4,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 18),
                          ElevatedButton.icon(
                            key: const Key('my_fav_doctors_browse_btn'),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const FindDoctorsScreen(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.search_rounded, size: 16),
                            label: const Text(
                              'Find Doctors',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.gsNavy,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 11,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView.separated(
                      key: const Key('my_fav_doctors_vertical_list'),
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                      itemCount: myDocs.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, index) =>
                          _buildFavouriteDoctorCard(context, myDocs[index]),
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildFavouriteDoctorCard(BuildContext context, DoctorModel doc) {
    final cleanRaw = doc.name.replaceAll('Dr.', '').replaceAll('Dr ', '').trim();
    final initial = cleanRaw.isNotEmpty ? cleanRaw[0].toUpperCase() : 'D';
    final displayName = doc.name.trim().isEmpty
        ? 'Doctor'
        : (doc.name.trim().toLowerCase().startsWith('dr.') ||
                doc.name.trim().toLowerCase().startsWith('dr '))
            ? doc.name.trim()
            : 'Dr. ${doc.name.trim()}';
    final specText = doc.specialty.trim().isNotEmpty
        ? doc.specialty.trim()
        : 'General Specialist';
    final qualText = doc.qualification.trim();
    final expText =
        doc.experienceYears > 0 ? '${doc.experienceYears} yrs exp' : '';
    final clinicText = doc.clinicName.trim().isNotEmpty
        ? doc.clinicName.trim()
        : 'Independent Practice';
    final locationParts = <String>[
      if (doc.clinicAddress.trim().isNotEmpty) doc.clinicAddress.trim(),
      if (doc.city.trim().isNotEmpty &&
          !doc.clinicAddress
              .toLowerCase()
              .contains(doc.city.trim().toLowerCase()))
        doc.city.trim(),
      if (doc.state.trim().isNotEmpty &&
          !doc.clinicAddress
              .toLowerCase()
              .contains(doc.state.trim().toLowerCase()))
        doc.state.trim(),
      if (doc.pincode.trim().isNotEmpty &&
          !doc.clinicAddress.contains(doc.pincode.trim()))
        doc.pincode.trim(),
    ];
    final locationText = locationParts.isNotEmpty
        ? locationParts.join(', ')
        : 'Location not specified';
    // Strictly public clinic contact ONLY — NEVER display private personalPhone
    final publicClinicPhone = doc.formattedClinicContact;

    return Container(
      key: Key('fav_doctor_card_${doc.id}'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header: Profile Image + Full Name + Specialization + Favourite Heart Icon
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DoctorProfileScreen(doctor: doc),
                    ),
                  );
                },
                child: Container(
                  key: Key('fav_doctor_avatar_${doc.id}'),
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppTheme.gsNavy.withValues(alpha: 0.1),
                    border: Border.all(
                      color: AppTheme.gsNavy.withValues(alpha: 0.15),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  alignment: Alignment.center,
                  child: (doc.photoBytes != null && doc.photoBytes!.isNotEmpty)
                      ? Image.memory(
                          doc.photoBytes!,
                          width: 48,
                          height: 48,
                          fit: BoxFit.cover,
                        )
                      : (doc.profileImageUrl != null &&
                              doc.profileImageUrl!.trim().isNotEmpty)
                          ? GsCachedNetworkImage(
                              imageUrl: doc.profileImageUrl!.trim(),
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              errorWidget: Text(
                                initial,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 17,
                                  color: AppTheme.gsNavy,
                                ),
                              ),
                            )
                          : Text(
                              initial,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 17,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GestureDetector(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => DoctorProfileScreen(doctor: doc),
                      ),
                    );
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        key: Key('fav_doctor_name_${doc.id}'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5,
                          color: AppTheme.textDark,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        specText,
                        key: Key('fav_doctor_specialty_${doc.id}'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryBlue,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (qualText.isNotEmpty || expText.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (qualText.isNotEmpty) qualText,
                            if (expText.isNotEmpty) expText,
                          ].join(' • '),
                          key: Key('fav_doctor_qual_exp_${doc.id}'),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: Key('fav_doctor_heart_btn_${doc.id}'),
                tooltip: PatientLocaleService().t('remove_favourite_doctor'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                onPressed: () async {
                  await _patientService.removeDoctorFromMyDoctors(doc);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content:
                          Text('$displayName removed from Favourite Doctors.'),
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 2),
                    ),
                  );
                },
                icon: const Icon(
                  Icons.favorite_rounded,
                  color: AppTheme.gsRed,
                  size: 21,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Clinic Name, Location & Public Clinic Contact
          Row(
            children: [
              const Icon(
                Icons.local_hospital_outlined,
                size: 14,
                color: AppTheme.gsNavy,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  clinicText,
                  key: Key('fav_doctor_clinic_${doc.id}'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textDark,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                size: 14,
                color: Color(0xFF64748B),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  locationText,
                  key: Key('fav_doctor_location_${doc.id}'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textMedium,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (publicClinicPhone.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(
                  Icons.phone_outlined,
                  size: 14,
                  color: Color(0xFF047857),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SingleLinePhoneText(
                    publicClinicPhone,
                    label: 'Clinic Contact: ',
                    textKey: Key('fav_doctor_clinic_phone_${doc.id}'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF047857),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          // Two separate action buttons: | Book Visit | Refer a Friend |
          Row(
            key: Key('fav_doctor_actions_row_${doc.id}'),
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  key: Key('fav_doctor_book_visit_btn_${doc.id}'),
                  onPressed: doc.isAvailable
                      ? () => _handleBookVisit(context, doc)
                      : null,
                  icon: const Icon(Icons.calendar_month_rounded, size: 14),
                  label: Text(
                    PatientLocaleService().t('book_visit'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: Key('fav_doctor_refer_friend_btn_${doc.id}'),
                  onPressed: () => _handleReferFriend(context, doc),
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 14),
                  label: Text(
                    PatientLocaleService().t('refer_a_friend'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: AppTheme.gsNavy, width: 1.3),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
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
}
