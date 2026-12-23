import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/models/referral_model.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/utils/clinic_directions_helper.dart';
import 'clinic_department_selector.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/doctor_search_helper.dart';
import '../../../../core/widgets/denta_guru_logo.dart';
import '../../../../core/widgets/dental_ads_banner.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import '../../../../core/widgets/map_location_picker_dialog.dart';
import '../../../../core/widgets/recent_updates_preview_section.dart';
import '../../../../core/widgets/responsive_modal_sheet.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../../core/utils/appointment_whatsapp_helper.dart';
import '../../../../core/widgets/doctor_appointment_whatsapp_dialog.dart';
import '../../../../core/widgets/whatsapp_chat_modal.dart';

const Color _kSurfaceBg = Color(0xFFF8FAFC);
const Color _kBorder = Color(0xFFE2E8F0);
const Color _kSoftNavy = Color(0x14012A58);
const Color _kSoftBorder = Color(0x40012A58);
const Color _kSoftRedBg = Color(0x14FE3434);
const Color _kSoftRedBorder = Color(0x40FE3434);

// =============================================================================
// TOP HEADER (SHARED BY OVERVIEW & BOOKINGS? -> HEADER DESIGN MATCHES SCREENSHOTS)
// =============================================================================

class GsHealthClinicHeader extends StatelessWidget {
  final String clinicName;
  final int unreadNotifications;
  final VoidCallback onNotifications;
  final VoidCallback onProfile;

  const GsHealthClinicHeader({
    super.key,
    required this.clinicName,
    required this.unreadNotifications,
    required this.onNotifications,
    required this.onProfile,
  });

  @override
  Widget build(BuildContext context) {
    final trimmedClinic = clinicName.trim();
    final lowerClinic = trimmedClinic.toLowerCase();
    final isGeneric = trimmedClinic.isEmpty ||
        lowerClinic == 'patient' ||
        lowerClinic == 'user' ||
        lowerClinic == 'clinic';
    final displayClinic = isGeneric ? 'Clinic Workspace' : trimmedClinic;
    final canPop = Navigator.of(context).canPop();

    return Container(
      color: _kSurfaceBg,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Center(
                    child: GsHealthLogo(
                      height: 64,
                      alignment: Alignment.center,
                    ),
                  ),
                ),
                if (canPop)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(color: _kBorder),
                        ),
                        child: const Icon(
                          Icons.arrow_back_rounded,
                          size: 18,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Clinic dashboard',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMedium,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      displayClinic,
                      key: const Key('clinic_header_name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _ClinicCircleIconButton(
                key: const Key('clinic_notifications_button'),
                icon: Icons.notifications_none_rounded,
                badgeCount: unreadNotifications,
                onTap: onNotifications,
              ),
              const SizedBox(width: 10),
              _ClinicCircleIconButton(
                key: const Key('clinic_profile_button'),
                icon: Icons.person_outline_rounded,
                onTap: onProfile,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ClinicCircleIconButton extends StatelessWidget {
  final IconData icon;
  final int badgeCount;
  final VoidCallback onTap;

  const _ClinicCircleIconButton({
    super.key,
    required this.icon,
    this.badgeCount = 0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: _kBorder, width: 1.2),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Icon(icon, color: AppTheme.gsNavy, size: 22),
              if (badgeCount > 0)
                Positioned(
                  top: 2,
                  right: 0,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 18),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.gsRed,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: Text(
                      badgeCount > 9 ? '9+' : '$badgeCount',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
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

// =============================================================================
// CLINIC OVERVIEW (ONE CONTINUOUS SCROLLABLE PAGE)
// =============================================================================

class GsHealthClinicOverview extends StatefulWidget {
  final String clinicName;
  final String clinicLocation;
  final String coverImageUrl;
  final Uint8List? coverImageBytes;
  final bool isFeatured;
  final String featuredPlan;
  final int unreadNotifications;
  final int referralsCount;
  final int favouriteDoctorsCount;
  final int favouriteClinicsCount;
  final int sharedRecordsCount;
  final int visitsTodayCount;
  final int awaitingConfirmationCount;
  final int completedVisitsCount;
  final List<DoctorModel> attachedDoctors;
  final List<PatientConsultationRequest> recentAppointments;
  final List<PatientReferral> recentReferrals;
  final VoidCallback onNotifications;
  final VoidCallback onProfile;
  final VoidCallback onEditDetails;
  final VoidCallback onOpenFeaturedPlan;
  final VoidCallback onOpenReferrals;
  final VoidCallback? onOpenFavouriteDoctors;
  final VoidCallback? onOpenFavouriteClinics;
  final VoidCallback? onOpenSharedRecords;
  final VoidCallback? onReferPatient;
  final VoidCallback onOpenAdvertise;
  final void Function(String bookingFilter) onTapBookingsStat;
  final VoidCallback? onViewAllAppointments;
  final VoidCallback? onViewAllDoctors;
  final VoidCallback? onViewAllPatientActivity;
  final VoidCallback onAddDoctor;
  final Widget? verificationBanner;
  final Future<void> Function() onRefresh;
  final void Function(DoctorModel doc) onToggleDoctorStatus;
  final void Function(DoctorModel doc) onViewDoctorProfile;
  final void Function(DoctorModel doc) onEditDoctor;
  final void Function(DoctorModel doc) onManageDoctorSlots;
  final void Function(DoctorModel doc) onRemoveDoctor;

  const GsHealthClinicOverview({
    super.key,
    required this.clinicName,
    required this.clinicLocation,
    required this.coverImageUrl,
    this.coverImageBytes,
    required this.isFeatured,
    required this.featuredPlan,
    required this.unreadNotifications,
    required this.referralsCount,
    this.favouriteDoctorsCount = 0,
    this.favouriteClinicsCount = 0,
    this.sharedRecordsCount = 0,
    required this.visitsTodayCount,
    required this.awaitingConfirmationCount,
    required this.completedVisitsCount,
    required this.attachedDoctors,
    this.recentAppointments = const <PatientConsultationRequest>[],
    this.recentReferrals = const <PatientReferral>[],
    required this.onNotifications,
    required this.onProfile,
    required this.onEditDetails,
    required this.onOpenFeaturedPlan,
    required this.onOpenReferrals,
    this.onOpenFavouriteDoctors,
    this.onOpenFavouriteClinics,
    this.onOpenSharedRecords,
    this.onReferPatient,
    required this.onOpenAdvertise,
    required this.onTapBookingsStat,
    this.onViewAllAppointments,
    this.onViewAllDoctors,
    this.onViewAllPatientActivity,
    required this.onAddDoctor,
    this.verificationBanner,
    required this.onRefresh,
    required this.onToggleDoctorStatus,
    required this.onViewDoctorProfile,
    required this.onEditDoctor,
    required this.onManageDoctorSlots,
    required this.onRemoveDoctor,
  });

  @override
  State<GsHealthClinicOverview> createState() => _GsHealthClinicOverviewState();
}

class _GsHealthClinicOverviewState extends State<GsHealthClinicOverview> {
  final PageController _adController = PageController();
  int _adIndex = 0;

  @override
  void dispose() {
    _adController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clinicAds = sponsoredAdsForClinic();
    final cleanLocation = widget.clinicLocation.trim();
    final doctors = widget.attachedDoctors;

    return Container(
      color: _kSurfaceBg,
      child: Column(
        children: [
          GsHealthClinicHeader(
            clinicName: widget.clinicName,
            unreadNotifications: widget.unreadNotifications,
            onNotifications: widget.onNotifications,
            onProfile: widget.onProfile,
          ),
          Expanded(
            child: RefreshIndicator(
              color: AppTheme.gsNavy,
              onRefresh: widget.onRefresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.verificationBanner != null) widget.verificationBanner!,
                    // 1. Clinic Cover Card + Edit details pill
                    _ClinicCoverCard(
                      clinicName: widget.clinicName,
                      coverImageUrl: widget.coverImageUrl,
                      coverImageBytes: widget.coverImageBytes,
                      onEditDetails: widget.onEditDetails,
                    ),
                    const SizedBox(height: 10),

                    // 2. Clinic Address Row
                    InkWell(
                      onTap: widget.onEditDetails,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 2),
                              child: Icon(
                                Icons.location_on_outlined,
                                size: 17,
                                color: AppTheme.gsRed,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                cleanLocation.isNotEmpty
                                    ? cleanLocation
                                    : 'Location not set — tap Edit details to add address',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: cleanLocation.isNotEmpty
                                      ? AppTheme.textMedium
                                      : AppTheme.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 3. Sponsored Carousel
                    if (clinicAds.isNotEmpty) ...[
                      SizedBox(
                        height: 148,
                        child: PageView.builder(
                          controller: _adController,
                          itemCount: clinicAds.length,
                          onPageChanged: (idx) => setState(() => _adIndex = idx),
                          itemBuilder: (_, idx) => _ClinicAdCard(
                            ad: clinicAds[idx],
                            onTap: () => _launchSponsor(clinicAds[idx].website),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(clinicAds.length, (i) {
                          final active = i == _adIndex;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            height: 6,
                            width: active ? 20 : 6,
                            decoration: BoxDecoration(
                              color: active
                                  ? AppTheme.gsNavy
                                  : const Color(0xFFCBD5E1),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 18),
                    ],

                    // 4. Featured Clinic Card
                    _ClinicFeaturedCard(
                      isFeatured: widget.isFeatured,
                      featuredPlan: widget.featuredPlan,
                      onTap: widget.onOpenFeaturedPlan,
                    ),
                    const SizedBox(height: 12),

                    // 5. Patient Referrals Section (latest 2 preview + Refer Patient + View All)
                    _ClinicPatientReferralsSection(
                      clinicName: widget.clinicName,
                      referrals: widget.recentReferrals,
                      referralsCount: widget.referralsCount,
                      onOpenReferrals: widget.onOpenReferrals,
                      onReferPatient: widget.onReferPatient,
                    ),
                    const SizedBox(height: 12),

                    // 5b. My Favourite Doctors & My Favourite Clinics (matching Patient Dashboard UI pattern)
                    if (widget.onOpenFavouriteDoctors != null) ...[
                      _ClinicFavouriteSummaryCard(
                        key: const Key('clinic_open_favourite_doctors_card'),
                        badgeKey: const Key('clinic_fav_doctors_count_badge'),
                        icon: Icons.medical_services_rounded,
                        title: 'My Favourite Doctors',
                        subtitle: widget.favouriteDoctorsCount > 0
                            ? '${widget.favouriteDoctorsCount} • Favourite ${widget.favouriteDoctorsCount == 1 ? 'Doctor' : 'Doctors'}'
                            : 'No Favourite Doctors Yet',
                        count: widget.favouriteDoctorsCount,
                        onTap: widget.onOpenFavouriteDoctors!,
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (widget.onOpenFavouriteClinics != null) ...[
                      _ClinicFavouriteSummaryCard(
                        key: const Key('clinic_open_favourite_clinics_card'),
                        badgeKey: const Key('clinic_fav_clinics_count_badge'),
                        icon: Icons.local_hospital_rounded,
                        title: 'My Favourite Clinics',
                        subtitle: widget.favouriteClinicsCount > 0
                            ? '${widget.favouriteClinicsCount} • Favourite ${widget.favouriteClinicsCount == 1 ? 'Clinic' : 'Clinics'}'
                            : 'No Favourite Clinics Yet',
                        count: widget.favouriteClinicsCount,
                        onTap: widget.onOpenFavouriteClinics!,
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (widget.onOpenSharedRecords != null) ...[
                      _ClinicFavouriteSummaryCard(
                        key: const Key('clinic_open_shared_records_card'),
                        badgeKey: const Key('clinic_shared_records_count_badge'),
                        icon: Icons.folder_shared_rounded,
                        title: 'Shared Patient Records',
                        subtitle: widget.sharedRecordsCount > 0
                            ? '${widget.sharedRecordsCount} • Authorized ${widget.sharedRecordsCount == 1 ? 'Record' : 'Records'}'
                            : 'No Shared Records Yet',
                        count: widget.sharedRecordsCount,
                        onTap: widget.onOpenSharedRecords!,
                      ),
                      const SizedBox(height: 12),
                    ],

                    // 6. Advertise on GS HEALTH Card
                    _ClinicActionListCard(
                      key: const Key('clinic_advertise_card'),
                      icon: Icons.campaign_outlined,
                      iconColor: AppTheme.gsRed,
                      backgroundColor: _kSoftNavy,
                      borderColor: _kSoftBorder,
                      title: 'Advertise on GS HEALTH',
                      subtitle:
                          'Request a sponsored banner for patients and doctors',
                      onTap: widget.onOpenAdvertise,
                    ),
                    const SizedBox(height: 18),

                    // 7. 2x2 Stats Grid
                    LayoutBuilder(
                      builder: (context, constraints) {
                        const spacing = 12.0;
                        final cardWidth = (constraints.maxWidth - spacing) / 2;
                        return Wrap(
                          spacing: spacing,
                          runSpacing: spacing,
                          children: [
                            _ClinicStatCard(
                              key: const Key('clinic_stat_visits_today'),
                              width: cardWidth,
                              value: widget.visitsTodayCount,
                              label: 'Visits today',
                              valueColor: AppTheme.gsNavy,
                              onTap: () => widget.onTapBookingsStat('All'),
                            ),
                            _ClinicStatCard(
                              key: const Key('clinic_stat_awaiting'),
                              width: cardWidth,
                              value: widget.awaitingConfirmationCount,
                              label: 'Awaiting confirmation',
                              valueColor: widget.awaitingConfirmationCount > 0
                                  ? AppTheme.gsRed
                                  : AppTheme.gsNavy,
                              accentBorder: widget.awaitingConfirmationCount > 0,
                              onTap: () => widget.onTapBookingsStat('Pending'),
                            ),
                            _ClinicStatCard(
                              key: const Key('clinic_stat_completed'),
                              width: cardWidth,
                              value: widget.completedVisitsCount,
                              label: 'Completed visits',
                              valueColor: AppTheme.gsNavy,
                              onTap: () => widget.onTapBookingsStat('Completed'),
                            ),
                            _ClinicStatCard(
                              key: const Key('clinic_stat_doctors'),
                              width: cardWidth,
                              value: doctors.length,
                              label: 'Attached doctors',
                              valueColor: AppTheme.gsRed,
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 24),

                    // 8. Latest Appointments Preview (Max 2 + View All)
                    _buildClinicLatestAppointmentsSection(),
                    const SizedBox(height: 22),

                    // 9. Recently Added Doctors Preview (Max 2 + View All)
                    Row(
                      key: const Key('clinic_recently_added_doctors_section'),
                      children: [
                        Expanded(
                          child: Text(
                            'Recently Added Doctors (${doctors.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.gsNavy,
                            ),
                          ),
                        ),
                        if (widget.onViewAllDoctors != null)
                          TextButton(
                            key: const Key('clinic_view_all_doctors_btn'),
                            onPressed: widget.onViewAllDoctors,
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'View All',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.gsNavy,
                                  ),
                                ),
                                SizedBox(width: 2),
                                Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.gsNavy),
                              ],
                            ),
                          ),
                        const SizedBox(width: 6),
                        ElevatedButton.icon(
                          key: const Key('clinic_add_doctor_button'),
                          onPressed: widget.onAddDoctor,
                          icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                          label: const Text(
                            'Add Doctor',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsRed,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (doctors.isEmpty)
                      const _ClinicEmptyCard(
                        icon: Icons.medical_services_outlined,
                        title: 'No doctors attached yet',
                        subtitle:
                            'Add verified specialists to your clinic team using Add Doctor.',
                      )
                    else
                      ...takeLatestPreviewRecords<DoctorModel>(
                        doctors.reversed,
                        limit: kDashboardRecentPreviewLimit,
                      ).map(
                        (doc) => _ClinicDoctorCard(
                          doc: doc,
                          onToggleStatus: () => widget.onToggleDoctorStatus(doc),
                          onViewProfile: () => widget.onViewDoctorProfile(doc),
                          onEdit: () => widget.onEditDoctor(doc),
                          onManageSlots: () => widget.onManageDoctorSlots(doc),
                          onRemove: () => widget.onRemoveDoctor(doc),
                        ),
                      ),
                    const SizedBox(height: 18),

                    // 10. Recent Patient Activity Preview (Max 2 + View All)
                    _buildClinicRecentPatientActivitySection(),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClinicLatestAppointmentsSection() {
    final latestAppts = takeLatestPreviewRecords<PatientConsultationRequest>(
      widget.recentAppointments,
      limit: kDashboardRecentPreviewLimit,
      compareDesc: (a, b) => b.submittedAt.compareTo(a.submittedAt),
    );
    final openAll = widget.onViewAllAppointments ?? () => widget.onTapBookingsStat('All');

    return RecentUpdatesPreviewSection(
      sectionKey: const Key('clinic_latest_appointments_section'),
      viewAllKey: const Key('clinic_view_all_appointments_btn'),
      emptyStateKey: const Key('clinic_latest_appointments_empty'),
      title: 'Latest Appointments',
      totalCount: widget.recentAppointments.length,
      icon: Icons.calendar_today_outlined,
      onViewAll: openAll,
      emptyIcon: Icons.event_busy_rounded,
      emptyTitle: 'No clinic appointments yet.',
      emptySubtitle: 'Appointments booked with your clinic doctors will appear here.',
      previewChildren: latestAppts.asMap().entries.map((entry) {
        final idx = entry.key;
        final req = entry.value;
        final docLabel = req.displayDoctorName.trim().isNotEmpty
            ? req.displayDoctorName.trim()
            : (req.assignedDoctorName?.trim().isNotEmpty == true
                ? req.assignedDoctorName!.trim()
                : 'Clinic Doctor');
        final dtLabel = (req.confirmedDate != null && req.confirmedDate!.trim().isNotEmpty)
            ? req.confirmedDate!.split('T').first
            : '${req.submittedAt.toLocal().day}/${req.submittedAt.toLocal().month}/${req.submittedAt.toLocal().year}';
        final slotLabel = (req.confirmedTimeSlot != null && req.confirmedTimeSlot!.trim().isNotEmpty)
            ? ' • ${req.confirmedTimeSlot}'
            : '';
        return RecentUpdatePreviewCard(
          cardKey: Key('clinic_latest_appointment_card_$idx'),
          leadingIcon: Icons.event_available_rounded,
          title: req.patientName.trim().isNotEmpty ? req.patientName.trim() : 'Patient',
          subtitle: '$docLabel • ${req.problemCategory.trim().isNotEmpty ? req.problemCategory.trim() : "Consultation"}',
          metaLine: '$dtLabel$slotLabel',
          statusLabel: req.status.trim().isNotEmpty ? req.status.trim() : 'Pending',
          onTap: openAll,
        );
      }).toList(),
    );
  }

  Widget _buildClinicRecentPatientActivitySection() {
    final latestActivity = takeLatestPreviewRecords<PatientConsultationRequest>(
      widget.recentAppointments,
      limit: kDashboardRecentPreviewLimit,
      compareDesc: (a, b) => b.submittedAt.compareTo(a.submittedAt),
    );
    final openAll = widget.onViewAllPatientActivity ??
        widget.onViewAllAppointments ??
        () => widget.onTapBookingsStat('All');

    return RecentUpdatesPreviewSection(
      sectionKey: const Key('clinic_recent_patient_activity_section'),
      viewAllKey: const Key('clinic_view_all_patient_activity_btn'),
      emptyStateKey: const Key('clinic_recent_patient_activity_empty'),
      title: 'Recent Patient Activity',
      totalCount: widget.recentAppointments.length,
      icon: Icons.people_outline_rounded,
      onViewAll: openAll,
      emptyIcon: Icons.people_outline_rounded,
      emptyTitle: 'No recent patient activity yet.',
      emptySubtitle: 'Recent patient consultations and visit records will appear here.',
      previewChildren: latestActivity.asMap().entries.map((entry) {
        final idx = entry.key;
        final req = entry.value;
        final dt = req.submittedAt.toLocal();
        final dateStr = '${dt.day}/${dt.month}/${dt.year}';
        return RecentUpdatePreviewCard(
          cardKey: Key('clinic_recent_patient_activity_card_$idx'),
          leadingIcon: Icons.person_outline_rounded,
          title: req.patientName.trim().isNotEmpty ? req.patientName.trim() : 'Patient',
          subtitle: req.problemCategory.trim().isNotEmpty ? req.problemCategory.trim() : 'Patient Visit',
          metaLine: '$dateStr${req.patientPhone.trim().isNotEmpty ? " • ${req.patientPhone.trim()}" : ""}',
          statusLabel: req.status.trim().isNotEmpty ? req.status.trim() : 'Active',
          onTap: openAll,
        );
      }).toList(),
    );
  }

  Future<void> _launchSponsor(String website) async {
    final uri = Uri.tryParse(website);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

class _ClinicCoverCard extends StatelessWidget {
  final String clinicName;
  final String coverImageUrl;
  final Uint8List? coverImageBytes;
  final VoidCallback onEditDetails;

  const _ClinicCoverCard({
    required this.clinicName,
    required this.coverImageUrl,
    this.coverImageBytes,
    required this.onEditDetails,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Container(
        height: 190,
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border.all(color: _kBorder),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (coverImageBytes != null)
              Image.memory(coverImageBytes!, fit: BoxFit.cover)
            else if (coverImageUrl.trim().isNotEmpty)
              GsCachedNetworkImage(
                imageUrl: coverImageUrl.trim(),
                fit: BoxFit.cover,
                cacheWidth: 800,
                errorWidget: _ClinicCoverPlaceholder(clinicName: clinicName),
              )
            else
              _ClinicCoverPlaceholder(clinicName: clinicName),
            Positioned(
              right: 12,
              bottom: 12,
              child: Material(
                color: AppTheme.gsNavy.withValues(alpha: 0.90),
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  key: const Key('clinic_edit_details_button'),
                  onTap: onEditDetails,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.edit_outlined,
                          size: 16,
                          color: Colors.white,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Edit details',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClinicCoverPlaceholder extends StatelessWidget {
  final String clinicName;

  const _ClinicCoverPlaceholder({required this.clinicName});

  @override
  Widget build(BuildContext context) {
    final clean = clinicName.trim();
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTheme.gsNavy, Color(0xFF113B70), Color(0xFF1E4E8C)],
        ),
      ),
      padding: const EdgeInsets.all(20),
      child: Stack(
        children: [
          Positioned(
            right: -12,
            top: -12,
            child: Icon(
              Icons.local_hospital_rounded,
              size: 130,
              color: Colors.white.withValues(alpha: 0.12),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppTheme.gsRed,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'GS HEALTH CLINIC',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                clean.isNotEmpty ? clean : 'Add clinic cover photo',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Tap Edit details to update clinic photo and location',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.88),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ClinicAdCard extends StatelessWidget {
  final DentalAd ad;
  final VoidCallback onTap;

  const _ClinicAdCard({required this.ad, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF012A58), AppTheme.gsNavy, Color(0xFF012A58)],
                  ),
                ),
              ),
              Positioned(
                right: -12,
                top: 12,
                child: Icon(
                  ad.icon,
                  size: 130,
                  color: Colors.white.withValues(alpha: 0.10),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.gsRed,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'SPONSORED',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          Icons.open_in_new_rounded,
                          color: Colors.white.withValues(alpha: 0.85),
                          size: 18,
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      ad.brand,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      ad.tagline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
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
}

class _ClinicFeaturedCard extends StatelessWidget {
  final bool isFeatured;
  final String featuredPlan;
  final VoidCallback onTap;

  const _ClinicFeaturedCard({
    required this.isFeatured,
    required this.featuredPlan,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = isFeatured ? const Color(0x14FE3434) : Colors.white;
    final borderColor = isFeatured ? _kSoftRedBorder : _kBorder;
    final title =
        isFeatured ? "You're a Featured clinic" : 'Promote as a Featured clinic';
    final subtitle = isFeatured
        ? (featuredPlan.trim().isNotEmpty
            ? 'Active plan: ${featuredPlan.trim()} · Tap to manage'
            : 'Manage or renew your Featured plan')
        : 'Stand out in GS HEALTH patient & doctor searches';

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: const Key('clinic_featured_card'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor, width: 1.2),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isFeatured
                      ? AppTheme.gsRed.withValues(alpha: 0.12)
                      : _kSoftNavy,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  isFeatured ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: AppTheme.gsRed,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textMedium,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppTheme.gsNavy,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClinicFavouriteSummaryCard extends StatelessWidget {
  final Key badgeKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final int count;
  final VoidCallback onTap;

  const _ClinicFavouriteSummaryCard({
    super.key,
    required this.badgeKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _kBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  icon,
                  color: AppTheme.gsNavy,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF64748B),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                key: badgeKey,
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: count > 0
                      ? AppTheme.gsRed.withValues(alpha: 0.1)
                      : AppTheme.gsNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: count > 0 ? AppTheme.gsRed : AppTheme.gsNavy,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.chevron_right_rounded,
                color: Color(0xFF64748B),
                size: 24,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClinicActionListCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color backgroundColor;
  final Color borderColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ClinicActionListCard({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.backgroundColor,
    required this.borderColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor, width: 1.2),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kBorder),
                ),
                child: Icon(icon, color: iconColor, size: 21),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.gsNavy,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textMedium,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppTheme.gsNavy,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClinicStatCard extends StatelessWidget {
  final double width;
  final int value;
  final String label;
  final Color valueColor;
  final bool accentBorder;
  final VoidCallback? onTap;

  const _ClinicStatCard({
    super.key,
    required this.width,
    required this.value,
    required this.label,
    required this.valueColor,
    this.accentBorder = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            constraints: const BoxConstraints(minHeight: 100),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: accentBorder ? _kSoftRedBorder : _kBorder,
                width: 1.2,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '$value',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: valueColor,
                    height: 1.05,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textMedium,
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

class _ClinicDoctorCard extends StatelessWidget {
  final DoctorModel doc;
  final VoidCallback onToggleStatus;
  final VoidCallback onViewProfile;
  final VoidCallback onEdit;
  final VoidCallback onManageSlots;
  final VoidCallback onRemove;

  const _ClinicDoctorCard({
    required this.doc,
    required this.onToggleStatus,
    required this.onViewProfile,
    required this.onEdit,
    required this.onManageSlots,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final isActive = doc.status.toLowerCase() != 'offline' &&
        doc.status.toLowerCase() != 'inactive';
    final statusLabel = isActive ? 'Active' : 'Inactive';
    final verStatus = doc.verificationStatus.trim().toUpperCase();
    final isVerified = verStatus.isEmpty || verStatus == 'VERIFIED';

    return Container(
      key: Key('clinic_doctor_card_${doc.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _kBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                key: Key('clinic_doctor_image_${doc.id}'),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: 60,
                  height: 60,
                  color: _kSoftNavy,
                  child: doc.photoBytes != null
                      ? Image.memory(doc.photoBytes!, fit: BoxFit.cover)
                      : _ClinicDoctorInitialsAvatar(name: doc.name),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      doc.displayFullName,
                      key: Key('clinic_doctor_name_${doc.id}'),
                      softWrap: true,
                      style: const TextStyle(
                        fontSize: 15.5,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (isVerified)
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 15,
                            color: AppTheme.gsNavy,
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: isVerified ? _kSoftNavy : _kSoftRedBg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color:
                                  isVerified ? _kSoftBorder : _kSoftRedBorder,
                            ),
                          ),
                          child: Text(
                            isVerified ? 'VERIFIED' : verStatus,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color:
                                  isVerified ? AppTheme.gsNavy : AppTheme.gsRed,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            doc.specialty,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textDark,
                            ),
                          ),
                        ),
                        Text(
                          ' · ${doc.experienceYears} yrs',
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppTheme.textMedium,
                          ),
                        ),
                      ],
                    ),
                    if (doc.nextAvailableSlots.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Next slots: ${doc.nextAvailableSlots.take(2).join(', ')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF047857),
                        ),
                      ),
                    ],
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            doc.clinicName.trim().isNotEmpty
                                ? doc.clinicName
                                : 'Clinic Staff',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          key: Key('clinic_status_toggle_${doc.id}'),
                          onTap: onToggleStatus,
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: isActive ? _kSoftNavy : _kSoftRedBg,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color:
                                    isActive ? _kSoftBorder : _kSoftRedBorder,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: isActive
                                        ? AppTheme.gsNavy
                                        : AppTheme.gsRed,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  statusLabel,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: isActive
                                        ? AppTheme.gsNavy
                                        : AppTheme.gsRed,
                                  ),
                                ),
                              ],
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
          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: Key('clinic_view_profile_${doc.id}'),
                    onPressed: onViewProfile,
                    icon: const Icon(
                      Icons.person_outline_rounded,
                      size: 15,
                      color: AppTheme.gsNavy,
                    ),
                    label: const Text(
                      'View Profile',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppTheme.gsNavy),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                key: Key('clinic_edit_button_${doc.id}'),
                tooltip: 'Edit Doctor Details',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 19,
                  color: AppTheme.gsNavy,
                ),
                onPressed: onEdit,
              ),
              IconButton(
                key: Key('clinic_slots_button_${doc.id}'),
                tooltip: 'Update Availability Slots',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.event_available_rounded,
                  size: 19,
                  color: AppTheme.gsNavy,
                ),
                onPressed: onManageSlots,
              ),
              IconButton(
                key: Key('clinic_remove_button_${doc.id}'),
                tooltip: 'Remove Doctor from Clinic',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.person_remove_outlined,
                  size: 19,
                  color: AppTheme.gsRed,
                ),
                onPressed: onRemove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ClinicDoctorInitialsAvatar extends StatelessWidget {
  final String name;

  const _ClinicDoctorInitialsAvatar({required this.name});

  @override
  Widget build(BuildContext context) {
    final cleaned = name.replaceAll('Dr.', '').trim();
    final parts = cleaned.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final initials = parts.isEmpty
        ? ''
        : parts.length == 1
            ? parts.first.substring(0, 1).toUpperCase()
            : '${parts.first.substring(0, 1)}${parts.last.substring(0, 1)}'
                .toUpperCase();
    return Container(
      color: _kSoftNavy,
      alignment: Alignment.center,
      child: initials.isEmpty
          ? const Icon(Icons.person_rounded, color: AppTheme.gsNavy, size: 28)
          : Text(
              initials,
              style: const TextStyle(
                color: AppTheme.gsNavy,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
    );
  }
}

// =============================================================================
// CLINIC BOOKINGS TAB (SEPARATE SCREEN)
// =============================================================================

class GsHealthClinicBookingsView extends StatelessWidget {
  static const List<String> filters = [
    'All',
    'Pending',
    'Confirmed',
    'In Progress',
    'Delayed',
    'Rescheduled',
    'Completed',
    'Cancelled',
    'Rejected',
    'No Show',
  ];

  final List<PatientConsultationRequest> allBookings;
  final String selectedFilter;
  final Set<String> processingBookingIds;
  final Set<String> overlappingBookingIds;
  final ValueChanged<String> onSelectFilter;
  final ValueChanged<PatientConsultationRequest> onConfirmBooking;
  final ValueChanged<PatientConsultationRequest> onCancelBooking;
  final Future<void> Function() onRefresh;
  final String? clinicName;

  const GsHealthClinicBookingsView({
    super.key,
    required this.allBookings,
    required this.selectedFilter,
    required this.processingBookingIds,
    required this.overlappingBookingIds,
    required this.onSelectFilter,
    required this.onConfirmBooking,
    required this.onCancelBooking,
    required this.onRefresh,
    this.clinicName,
  });

  static String normalizeCategory(String rawStatus) {
    final s = rawStatus.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
    if (s.contains('reject') || s.contains('declin')) {
      return 'Rejected';
    }
    if (s.contains('cancel')) {
      return 'Cancelled';
    }
    if (s.contains('no_show') || s == 'noshow') {
      return 'No Show';
    }
    if (s.contains('complet')) {
      return 'Completed';
    }
    if (s == 'in_progress' || s.contains('started')) {
      return 'In Progress';
    }
    if (s.contains('delay')) {
      return 'Delayed';
    }
    if (s.contains('resched')) {
      return 'Rescheduled';
    }
    if (s.contains('confirm') || s.contains('accept') || s == 'approved' || s == 'scheduled') {
      return 'Confirmed';
    }
    return 'Pending';
  }

  /// Computes exact live counts for every supported appointment status from backend data.
  static Map<String, int> computeStatusCounts(
    List<PatientConsultationRequest> bookings,
  ) {
    final counts = <String, int>{
      for (final f in filters) f: 0,
    };
    counts['All'] = bookings.length;
    for (final b in bookings) {
      final cat = normalizeCategory(b.status);
      counts[cat] = (counts[cat] ?? 0) + 1;
    }
    return counts;
  }

  @override
  Widget build(BuildContext context) {
    final statusCounts = computeStatusCounts(allBookings);
    final filtered = selectedFilter == 'All'
        ? allBookings
        : allBookings
            .where((b) => normalizeCategory(b.status) == selectedFilter)
            .toList();

    return Container(
      color: _kSurfaceBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'All visits at your clinic',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textMedium,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Bookings',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.gsNavy,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 14),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: filters.map((filter) {
                      final selected = filter == selectedFilter;
                      final count = statusCounts[filter] ?? 0;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          key: Key('clinic_bookings_filter_$filter'),
                          onTap: () => onSelectFilter(filter),
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: selected ? AppTheme.gsNavy : Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: selected ? AppTheme.gsNavy : _kBorder,
                                width: 1.2,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  filter,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: selected
                                        ? Colors.white
                                        : AppTheme.gsNavy,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  key: Key('clinic_bookings_filter_count_$filter'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6.5,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? Colors.white.withValues(alpha: 0.22)
                                        : _kSoftNavy,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    '$count',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: selected
                                          ? Colors.white
                                          : AppTheme.gsNavy,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          if (overlappingBookingIds.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kSoftRedBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _kSoftRedBorder, width: 1.2),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: AppTheme.gsRed,
                    size: 20,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Overlapping Slot Alert Detected',
                          style: TextStyle(
                            color: AppTheme.gsRed,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Multiple patients are scheduled in the same doctor time slot.',
                          style: TextStyle(
                            color: AppTheme.textDark,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              color: AppTheme.gsNavy,
              onRefresh: onRefresh,
              child: filtered.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        _ClinicEmptyCard(
                          icon: Icons.calendar_today_outlined,
                          title: selectedFilter == 'All'
                              ? 'No clinic bookings yet'
                              : 'No $selectedFilter bookings',
                          subtitle:
                              'Patient visits scheduled with your doctors will appear here.',
                        ),
                      ],
                    )
                  : ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: filtered.length,
                      itemBuilder: (context, idx) {
                        final booking = filtered[idx];
                        return _ClinicBookingCard(
                          booking: booking,
                          clinicNameOverride: clinicName,
                          isProcessing:
                              processingBookingIds.contains(booking.id),
                          hasOverlap:
                              overlappingBookingIds.contains(booking.id),
                          onConfirm: () => onConfirmBooking(booking),
                          onCancel: () => onCancelBooking(booking),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClinicBookingCard extends StatelessWidget {
  final PatientConsultationRequest booking;
  final String? clinicNameOverride;
  final bool isProcessing;
  final bool hasOverlap;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  const _ClinicBookingCard({
    required this.booking,
    this.clinicNameOverride,
    required this.isProcessing,
    required this.hasOverlap,
    required this.onConfirm,
    required this.onCancel,
  });

  static String _weekdayAbbr(DateTime dt) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[(dt.weekday - 1).clamp(0, 6)];
  }

  static String _monthAbbr(DateTime dt) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return months[(dt.month - 1).clamp(0, 11)];
  }

  DateTime _resolveDate() {
    final raw = (booking.confirmedDate ?? '').trim();
    if (raw.isNotEmpty) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed;
    }
    return booking.submittedAt;
  }

  String _extractTimeText() {
    final raw = (booking.confirmedTimeSlot ?? '').trim();
    if (raw.isEmpty) return 'TBD';
    final match = RegExp(r'\d{1,2}:\d{2}(?:\s*[APap][Mm])?').firstMatch(raw);
    return match != null ? match.group(0)! : raw;
  }

  String _extractModeLabel() {
    final text =
        '${booking.problemCategory} ${booking.symptoms} ${booking.problemDescription} ${booking.adminNotes ?? ''}'
            .toLowerCase();
    if (text.contains('audio')) return 'AUDIO CALL';
    if (text.contains('video') || text.contains('online') || text.contains('tele')) {
      return 'ONLINE';
    }
    return 'IN-CLINIC';
  }

  @override
  Widget build(BuildContext context) {
    final category = GsHealthClinicBookingsView.normalizeCategory(booking.status);
    final dt = _resolveDate();
    final dayAbbr = _weekdayAbbr(dt);
    final dateDisplay = '$dayAbbr, ${dt.day} ${_monthAbbr(dt)}';
    final timeText = _extractTimeText();
    final doctorName = booking.displayDoctorName.trim();
    final doctorSpec = booking.displayDoctorSpecialty.trim();
    final doctorDisplay = (doctorName.isNotEmpty && doctorSpec.isNotEmpty && !doctorName.toLowerCase().contains(doctorSpec.toLowerCase()))
        ? '$doctorName • $doctorSpec'
        : (doctorName.isNotEmpty ? doctorName : doctorSpec);
    final clinicContactNumber = booking.displayClinicPhone.isNotEmpty
        ? booking.displayClinicPhone
        : (PatientProblemService().resolveClinic(explicitClinicName: booking.displayDoctorClinic)?.phone.trim() ?? '');
    final modeLabel = _extractModeLabel();
    final rawPatient = booking.patientName.trim().isNotEmpty
        ? booking.patientName.trim()
        : 'Patient';
    final rawPatientId = (booking.patientId ?? '').trim();
    final shortPatientId = rawPatientId.length > 8 ? rawPatientId.substring(0, 8).toUpperCase() : rawPatientId;
    final rawCategory = booking.problemCategory.trim();
    final patientHeader =
        rawCategory.isNotEmpty ? '$rawPatient • $rawCategory' : rawPatient;
    final phone = booking.patientPhone.trim();
    final subtitleParts = <String>[
      dateDisplay,
      if (shortPatientId.isNotEmpty) 'ID: $shortPatientId',
      if (phone.isNotEmpty) phone,
    ];
    final subtitleText = subtitleParts.join(' · ');
    final note = booking.problemDescription.trim().isNotEmpty
        ? booking.problemDescription.trim()
        : booking.symptoms.trim();
    final rawAdminNotes = (booking.adminNotes ?? '').trim();
    final bool isReferralBooking = rawAdminNotes.toLowerCase().contains('referral') ||
        note.toLowerCase().contains('referred by');
    final String referralSourceLabel = rawAdminNotes.toLowerCase().startsWith('referral source:')
        ? rawAdminNotes
        : (note.toLowerCase().startsWith('referred by ') ? note : 'Referred Patient');

    late final Color statusBg;
    late final Color statusFg;
    switch (category) {
      case 'Pending':
        statusBg = const Color(0x14FE3434);
        statusFg = const Color(0xFFFE3434);
        break;
      case 'Confirmed':
        statusBg = _kSoftNavy;
        statusFg = AppTheme.gsNavy;
        break;
      case 'In Progress':
      case 'Delayed':
        statusBg = const Color(0xFFFEF3C7);
        statusFg = const Color(0xFF92400E);
        break;
      case 'Rescheduled':
        statusBg = const Color(0xFFE0F2FE);
        statusFg = const Color(0xFF0369A1);
        break;
      case 'Completed':
        statusBg = const Color(0xFFDCFCE7);
        statusFg = const Color(0xFF047857);
        break;
      case 'Rejected':
      case 'No Show':
        statusBg = _kSoftRedBg;
        statusFg = const Color(0xFFDC2626);
        break;
      case 'Cancelled':
      default:
        statusBg = const Color(0xFFF1F5F9);
        statusFg = AppTheme.textMedium;
        break;
    }

    return Container(
      key: Key('clinic_booking_card_${booking.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: hasOverlap ? AppTheme.gsRed : _kBorder,
          width: hasOverlap ? 1.5 : 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left Time Pill
              Container(
                width: 70,
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: _kSoftNavy,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      dayAbbr,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMedium,
                      ),
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        timeText,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              // Right Details
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            patientHeader,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.gsNavy,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            category,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: statusFg,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitleText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.textMedium,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (doctorDisplay.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          const Icon(
                            Icons.medical_services_outlined,
                            size: 14,
                            color: AppTheme.gsNavy,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              doctorDisplay,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (clinicContactNumber.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Icon(
                            Icons.phone_outlined,
                            size: 13.5,
                            color: Color(0xFF047857),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: SingleLinePhoneText(
                              clinicContactNumber,
                              label: 'Clinic Contact: ',
                              textKey: Key('clinic_booking_clinic_phone_${booking.id}'),
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF047857),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: modeLabel == 'IN-CLINIC'
                                ? const Color(0xFFF1F5F9)
                                : _kSoftNavy,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                modeLabel == 'IN-CLINIC'
                                    ? Icons.apartment_rounded
                                    : Icons.call_rounded,
                                size: 12,
                                color: AppTheme.gsNavy,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                modeLabel,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.gsNavy,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (isReferralBooking)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: _kSoftRedBg,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: _kSoftRedBorder),
                            ),
                            child: Text(
                              referralSourceLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.gsRed,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (note.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '"$note"',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textMedium,
                        ),
                      ),
                    ],
                    if (hasOverlap) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _kSoftRedBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: _kSoftRedBorder),
                        ),
                        child: const Text(
                          'Overlapping Slot Conflict with another patient',
                          style: TextStyle(
                            color: AppTheme.gsRed,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (category == 'Pending' || category != 'Cancelled') ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (category == 'Pending') ...[
                  ElevatedButton(
                    key: Key('clinic_booking_confirm_${booking.id}'),
                    onPressed: isProcessing ? null : onConfirm,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: isProcessing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Confirm',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                  ElevatedButton(
                    key: Key('clinic_booking_cancel_${booking.id}'),
                    onPressed: isProcessing ? null : onCancel,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kSoftRedBg,
                      foregroundColor: AppTheme.gsRed,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: _kSoftRedBorder),
                      ),
                    ),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
                OutlinedButton.icon(
                  key: Key('clinic_booking_chat_${booking.id}'),
                  onPressed: () {
                    WhatsAppChatModal.show(
                      context,
                      patientName: rawPatient,
                      doctorName: doctorName.isNotEmpty ? doctorName : 'Doctor',
                      currentUserRole: 'Clinic',
                      patientId: rawPatientId.isNotEmpty ? rawPatientId : null,
                      doctorId: booking.assignedDoctorId ?? booking.preferredDoctorId,
                      clinicName: (clinicNameOverride?.trim().isNotEmpty == true)
                          ? clinicNameOverride!.trim()
                          : booking.displayDoctorClinic,
                    );
                  },
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 15),
                  label: const Text(
                    'Chat',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: AppTheme.gsNavy),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                ElevatedButton.icon(
                  key: Key('clinic_booking_whatsapp_${booking.id}'),
                  onPressed: () {
                    final digits =
                        AppointmentWhatsAppHelper.formatWhatsAppDigits(phone);
                    if (digits.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Patient mobile number is missing or invalid for WhatsApp.',
                          ),
                          backgroundColor: Color(0xFFFE3434),
                        ),
                      );
                      return;
                    }
                    final effectiveClinicName =
                        (clinicNameOverride?.trim().isNotEmpty == true)
                            ? clinicNameOverride!.trim()
                            : (booking.displayDoctorClinic.trim().isNotEmpty
                                ? booking.displayDoctorClinic.trim()
                                : 'GS Health Clinic');
                    DoctorAppointmentWhatsAppDialog.show(
                      context,
                      appointmentId: booking.id,
                      patientName: rawPatient,
                      patientPhone: phone,
                      doctorName: doctorName.isNotEmpty ? doctorName : '',
                      clinicName: effectiveClinicName,
                      clinicContactNumber: clinicContactNumber,
                      appointmentDate: dateDisplay,
                      appointmentTime: timeText,
                      consultationMode: modeLabel,
                      problemCategory: rawCategory,
                      statusLabel: category,
                    );
                  },
                  icon: const Icon(Icons.chat_rounded, size: 15),
                  label: const Text(
                    'WhatsApp',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF047857),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _CancelClinicBookingDialog extends StatefulWidget {
  final String patientName;

  const _CancelClinicBookingDialog({required this.patientName});

  @override
  State<_CancelClinicBookingDialog> createState() =>
      _CancelClinicBookingDialogState();
}

class _CancelClinicBookingDialogState
    extends State<_CancelClinicBookingDialog> {
  final TextEditingController _reasonCtrl = TextEditingController();

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Text(
        'Cancel Booking',
        style: TextStyle(
          fontWeight: FontWeight.w800,
          color: AppTheme.gsNavy,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Cancel appointment for ${widget.patientName}?',
              style: const TextStyle(fontSize: 13.5, color: AppTheme.textDark),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('cancel_clinic_booking_reason_field'),
              controller: _reasonCtrl,
              decoration: InputDecoration(
                labelText: 'Reason (optional)',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep Booking'),
        ),
        ElevatedButton(
          key: const Key('confirm_cancel_clinic_booking_button'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.gsRed,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, _reasonCtrl.text.trim()),
          child: const Text('Confirm Cancel'),
        ),
      ],
    );
  }
}

Future<String?> showCancelClinicBookingDialog(
  BuildContext context, {
  required String patientName,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _CancelClinicBookingDialog(patientName: patientName),
  );
}

class _ClinicEmptyCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _ClinicEmptyCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              color: _kSoftNavy,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: AppTheme.gsNavy, size: 24),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textMedium,
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// CLINIC MODAL BOTTOM SHEETS (EDIT DETAILS, FEATURED, REFERRALS, ADS, PROFILE, NOTIFS)
// =============================================================================

const int kMaxClinicCoverImageBytes = 5 * 1024 * 1024;

class PickedClinicCoverImage {
  final Uint8List bytes;
  final String fileName;
  final String mimeType;

  const PickedClinicCoverImage({
    required this.bytes,
    required this.fileName,
    required this.mimeType,
  });
}

@visibleForTesting
Future<PickedClinicCoverImage?> Function()? debugPickClinicCoverImageOverride;

({bool ok, String mimeType, String? error}) validateClinicCoverPhotoBytes(
  Uint8List bytes, {
  required String fileName,
  String? mimeType,
}) {
  if (bytes.isEmpty) {
    return (
      ok: false,
      mimeType: '',
      error: 'Selected image is empty. Please choose another photo.',
    );
  }
  if (bytes.length > kMaxClinicCoverImageBytes) {
    return (
      ok: false,
      mimeType: '',
      error: 'Cover photo exceeds the 5 MB size limit. Please choose a smaller image.',
    );
  }

  final lowerName = fileName.trim().toLowerCase();
  final lowerMime = (mimeType ?? '').trim().toLowerCase();
  const allowedMimes = {'image/jpeg', 'image/jpg', 'image/png', 'image/webp'};
  if (lowerMime.isNotEmpty && !allowedMimes.contains(lowerMime)) {
    return (
      ok: false,
      mimeType: '',
      error: 'Unsupported format. Please select a JPG, JPEG, PNG, or WebP image.',
    );
  }
  if (lowerName.contains('.')) {
    final ext = lowerName.split('.').last;
    if (!{'jpg', 'jpeg', 'png', 'webp'}.contains(ext)) {
      return (
        ok: false,
        mimeType: '',
        error: 'Unsupported format. Please select a JPG, JPEG, PNG, or WebP image.',
      );
    }
  }

  if (bytes.length >= 12) {
    final isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    final isPng = bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A;
    final isWebp = bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;
    if (isJpeg) return (ok: true, mimeType: 'image/jpeg', error: null);
    if (isPng) return (ok: true, mimeType: 'image/png', error: null);
    if (isWebp) return (ok: true, mimeType: 'image/webp', error: null);
    return (
      ok: false,
      mimeType: '',
      error: 'Invalid image file. Only JPG, JPEG, PNG, and WebP images are supported.',
    );
  }

  return (
    ok: false,
    mimeType: '',
    error: 'Invalid image file. Only JPG, JPEG, PNG, and WebP images are supported.',
  );
}

Future<void> showEditClinicDetailsSheet({
  required BuildContext context,
  required String clinicId,
  required String initialName,
  required String initialLocation,
  String initialCity = '',
  String initialDistrict = '',
  String initialState = '',
  String initialPincode = '',
  String initialCountry = 'India',
  double? initialLatitude,
  double? initialLongitude,
  String initialPlaceId = '',
  required String initialCoverUrl,
  Uint8List? initialCoverBytes,
  List<MedicalSpecialtyModel>? availableDepartments,
  List<String> initialDepartmentIds = const [],
  List<String> initialDepartmentNames = const [],
  VoidCallback? onOpenProcedureRates,
  required Future<void> Function({
    required String name,
    required String location,
    required String coverUrl,
    Uint8List? coverBytes,
    bool removeCoverPhoto,
    List<String> departmentIds,
    List<String> departmentNames,
  }) onSave,
  Future<void> Function({
    required String name,
    required String location,
    required String city,
    required String district,
    required String state,
    required String pincode,
    required String country,
    double? latitude,
    double? longitude,
    required String placeId,
    required String coverUrl,
    Uint8List? coverBytes,
    bool removeCoverPhoto,
    List<String> departmentIds,
    List<String> departmentNames,
  })? onSaveWithLocation,
}) {
  final effectiveDepartments = availableDepartments ?? PatientProblemService().activeSpecialties;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      return _EditClinicDetailsBody(
        clinicId: clinicId,
        initialName: initialName,
        initialLocation: initialLocation,
        initialCity: initialCity,
        initialDistrict: initialDistrict,
        initialState: initialState,
        initialPincode: initialPincode,
        initialCountry: initialCountry,
        initialLatitude: initialLatitude,
        initialLongitude: initialLongitude,
        initialPlaceId: initialPlaceId,
        initialCoverUrl: initialCoverUrl,
        initialCoverBytes: initialCoverBytes,
        availableDepartments: effectiveDepartments,
        initialDepartmentIds: initialDepartmentIds,
        initialDepartmentNames: initialDepartmentNames,
        onOpenProcedureRates: onOpenProcedureRates == null
            ? null
            : () {
                Navigator.pop(ctx);
                onOpenProcedureRates();
              },
        onSave: onSave,
        onSaveWithLocation: onSaveWithLocation,
      );
    },
  );
}

class _EditClinicDetailsBody extends StatefulWidget {
  final String clinicId;
  final String initialName;
  final String initialLocation;
  final String initialCity;
  final String initialDistrict;
  final String initialState;
  final String initialPincode;
  final String initialCountry;
  final double? initialLatitude;
  final double? initialLongitude;
  final String initialPlaceId;
  final String initialCoverUrl;
  final Uint8List? initialCoverBytes;
  final List<MedicalSpecialtyModel> availableDepartments;
  final List<String> initialDepartmentIds;
  final List<String> initialDepartmentNames;
  final VoidCallback? onOpenProcedureRates;
  final Future<void> Function({
    required String name,
    required String location,
    required String coverUrl,
    Uint8List? coverBytes,
    bool removeCoverPhoto,
    List<String> departmentIds,
    List<String> departmentNames,
  }) onSave;
  final Future<void> Function({
    required String name,
    required String location,
    required String city,
    required String district,
    required String state,
    required String pincode,
    required String country,
    double? latitude,
    double? longitude,
    required String placeId,
    required String coverUrl,
    Uint8List? coverBytes,
    bool removeCoverPhoto,
    List<String> departmentIds,
    List<String> departmentNames,
  })? onSaveWithLocation;

  const _EditClinicDetailsBody({
    required this.clinicId,
    required this.initialName,
    required this.initialLocation,
    this.initialCity = '',
    this.initialDistrict = '',
    this.initialState = '',
    this.initialPincode = '',
    this.initialCountry = 'India',
    this.initialLatitude,
    this.initialLongitude,
    this.initialPlaceId = '',
    required this.initialCoverUrl,
    this.initialCoverBytes,
    this.availableDepartments = const [],
    this.initialDepartmentIds = const [],
    this.initialDepartmentNames = const [],
    this.onOpenProcedureRates,
    required this.onSave,
    this.onSaveWithLocation,
  });

  @override
  State<_EditClinicDetailsBody> createState() => _EditClinicDetailsBodyState();
}

class _EditClinicDetailsBodyState extends State<_EditClinicDetailsBody> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _locCtrl;
  late final TextEditingController _cityCtrl;
  late final TextEditingController _districtCtrl;
  late final TextEditingController _stateCtrl;
  late final TextEditingController _pincodeCtrl;
  late final TextEditingController _countryCtrl;
  double? _latitude;
  double? _longitude;
  String _placeId = '';

  String _existingCoverUrl = '';
  Uint8List? _existingCoverBytes;
  Uint8List? _pickedBytes;
  String _pickedFileName = '';
  String _pickedMimeType = '';
  bool _removedExistingCover = false;

  List<String> _selectedDepartmentIds = [];
  List<String> _selectedDepartmentNames = [];

  bool _isPicking = false;
  bool _isSaving = false;
  String? _statusMessage;
  String? _coverError;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _locCtrl = TextEditingController(text: widget.initialLocation);
    _cityCtrl = TextEditingController(text: widget.initialCity);
    _districtCtrl = TextEditingController(text: widget.initialDistrict);
    _stateCtrl = TextEditingController(text: widget.initialState);
    _pincodeCtrl = TextEditingController(text: widget.initialPincode);
    _countryCtrl = TextEditingController(
      text: widget.initialCountry.trim().isNotEmpty ? widget.initialCountry.trim() : 'India',
    );
    _latitude = widget.initialLatitude;
    _longitude = widget.initialLongitude;
    _placeId = widget.initialPlaceId.trim();
    _existingCoverUrl = widget.initialCoverUrl.trim();
    _existingCoverBytes = widget.initialCoverBytes;
    final normalizedDepts = ClinicDepartmentSelector.normalizeSelection(
      masterDepartments: widget.availableDepartments,
      selectedIds: widget.initialDepartmentIds,
      selectedNames: widget.initialDepartmentNames,
    );
    _selectedDepartmentIds = normalizedDepts.ids;
    _selectedDepartmentNames = normalizedDepts.names;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _locCtrl.dispose();
    _cityCtrl.dispose();
    _districtCtrl.dispose();
    _stateCtrl.dispose();
    _pincodeCtrl.dispose();
    _countryCtrl.dispose();
    super.dispose();
  }

  Future<void> _openIndiaLocationPicker() async {
    if (_isSaving) return;
    final picked = await MapLocationPickerDialog.show(
      context: context,
      initialAddress: _locCtrl.text.trim(),
      initialCity: _cityCtrl.text.trim(),
      initialDistrict: _districtCtrl.text.trim(),
      initialState: _stateCtrl.text.trim(),
      initialPincode: _pincodeCtrl.text.trim(),
      initialCountry: _countryCtrl.text.trim().isNotEmpty ? _countryCtrl.text.trim() : 'India',
      initialPlaceId: _placeId,
      initialMapsUrl: ClinicDirectionsHelper.extractSavedMapsUrl(placeId: _placeId) ?? '',
      initialLat: _latitude,
      initialLng: _longitude,
      isDentist: false,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (picked.address.isNotEmpty) _locCtrl.text = picked.address;
      if (picked.city.isNotEmpty) _cityCtrl.text = picked.city;
      if (picked.district.isNotEmpty) _districtCtrl.text = picked.district;
      if (picked.state.isNotEmpty) _stateCtrl.text = picked.state;
      if (picked.pincode.isNotEmpty) _pincodeCtrl.text = picked.pincode;
      if (picked.country.isNotEmpty) _countryCtrl.text = picked.country;
      _latitude = picked.latitude;
      _longitude = picked.longitude;
      _placeId = picked.placeId;
    });
  }

  bool get _hasVisiblePhoto =>
      _pickedBytes != null ||
      (!_removedExistingCover &&
          (_existingCoverBytes != null || _existingCoverUrl.isNotEmpty));

  Future<void> _pickCoverPhoto() async {
    if (_isPicking || _isSaving) return;
    setState(() {
      _isPicking = true;
      _coverError = null;
    });

    try {
      PickedClinicCoverImage? picked;
      final testOverride = debugPickClinicCoverImageOverride;
      if (testOverride != null) {
        picked = await testOverride();
      } else {
        final picker = ImagePicker();
        final XFile? file = await picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: 1920,
          imageQuality: 88,
        );
        if (file != null) {
          final bytes = await file.readAsBytes();
          final name = file.name.trim().isNotEmpty ? file.name.trim() : 'clinic_cover.jpg';
          final mime = (file.mimeType ?? '').trim();
          picked = PickedClinicCoverImage(
            bytes: bytes,
            fileName: name,
            mimeType: mime,
          );
        }
      }

      if (!mounted) return;
      if (picked == null) {
        setState(() => _isPicking = false);
        return;
      }

      final check = validateClinicCoverPhotoBytes(
        picked.bytes,
        fileName: picked.fileName,
        mimeType: picked.mimeType,
      );
      if (!check.ok) {
        setState(() {
          _isPicking = false;
          _coverError = check.error;
        });
        return;
      }

      setState(() {
        _isPicking = false;
        _pickedBytes = picked!.bytes;
        _pickedFileName = picked.fileName;
        _pickedMimeType = check.mimeType;
        _removedExistingCover = false;
        _coverError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isPicking = false;
        _coverError = 'Unable to select image from gallery. Please try again.';
      });
    }
  }

  void _removeCoverPhoto() {
    if (_isSaving) return;
    setState(() {
      _pickedBytes = null;
      _pickedFileName = '';
      _pickedMimeType = '';
      _removedExistingCover = true;
      _coverError = null;
    });
  }

  Future<void> _handleSave() async {
    final cleanName = _nameCtrl.text.trim();
    if (cleanName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Clinic name cannot be empty.'),
        ),
      );
      return;
    }

    setState(() {
      _isSaving = true;
      _coverError = null;
      _statusMessage = _pickedBytes != null ? 'Uploading cover photo...' : 'Saving clinic details...';
    });

    try {
      String finalCoverUrl = _removedExistingCover ? '' : _existingCoverUrl;
      Uint8List? finalCoverBytes = _removedExistingCover ? null : _existingCoverBytes;
      bool removeFlag = _removedExistingCover && _pickedBytes == null;

      if (_pickedBytes != null) {
        final uploadRes = await ApiService().uploadClinicCoverPhoto(
          clinicId: widget.clinicId,
          bytes: _pickedBytes!,
          fileName: _pickedFileName.isNotEmpty ? _pickedFileName : 'clinic_cover.jpg',
          mimeType: _pickedMimeType.isNotEmpty ? _pickedMimeType : 'image/jpeg',
        );
        if (!mounted) return;
        if (uploadRes['success'] != true) {
          // Preserve existing saved cover photo on upload failure
          setState(() {
            _isSaving = false;
            _statusMessage = null;
            _coverError = uploadRes['message']?.toString() ??
                'Failed to upload cover photo. Existing clinic photo was preserved.';
          });
          return;
        }
        final uploadedUrl = (uploadRes['coverImageUrl'] ?? '').toString().trim();
        if (uploadedUrl.isEmpty) {
          setState(() {
            _isSaving = false;
            _statusMessage = null;
            _coverError = 'Storage did not return a valid cover photo URL. Please try again.';
          });
          return;
        }
        // Evict previous cover photo URL (and overwritten URL) only after upload succeeds
        GsImageCacheManager.evictImageUrl(_existingCoverUrl);
        GsImageCacheManager.evictImageUrl(uploadedUrl);
        finalCoverUrl = uploadedUrl;
        finalCoverBytes = _pickedBytes;
        removeFlag = false;
      } else if (_removedExistingCover && _existingCoverUrl.isNotEmpty) {
        final delRes = await ApiService().removeClinicCoverPhoto(clinicId: widget.clinicId);
        if (!mounted) return;
        if (delRes['success'] != true) {
          setState(() {
            _isSaving = false;
            _statusMessage = null;
            _coverError = delRes['message']?.toString() ?? 'Could not remove cover photo. Please try again.';
          });
          return;
        }
        GsImageCacheManager.evictImageUrl(_existingCoverUrl);
        finalCoverUrl = '';
        finalCoverBytes = null;
        removeFlag = true;
      }

      if (!mounted) return;
      setState(() => _statusMessage = 'Saving clinic details...');

      if (widget.onSaveWithLocation != null) {
        await widget.onSaveWithLocation!(
          name: cleanName,
          location: _locCtrl.text.trim(),
          city: _cityCtrl.text.trim(),
          district: _districtCtrl.text.trim(),
          state: _stateCtrl.text.trim(),
          pincode: _pincodeCtrl.text.trim(),
          country: _countryCtrl.text.trim().isNotEmpty ? _countryCtrl.text.trim() : 'India',
          latitude: _latitude,
          longitude: _longitude,
          placeId: _placeId.trim(),
          coverUrl: finalCoverUrl,
          coverBytes: finalCoverBytes,
          removeCoverPhoto: removeFlag,
          departmentIds: List<String>.from(_selectedDepartmentIds),
          departmentNames: List<String>.from(_selectedDepartmentNames),
        );
      } else {
        await widget.onSave(
          name: cleanName,
          location: _locCtrl.text.trim(),
          coverUrl: finalCoverUrl,
          coverBytes: finalCoverBytes,
          removeCoverPhoto: removeFlag,
          departmentIds: List<String>.from(_selectedDepartmentIds),
          departmentNames: List<String>.from(_selectedDepartmentNames),
        );
      }

      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _statusMessage = null;
        _coverError = 'Failed to save clinic details: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const inputStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: Color(0xFF0F172A),
    );
    InputDecoration buildClinicInputDecoration({
      required String labelText,
      String? hintText,
      bool isDense = false,
      double radius = 12,
    }) {
      return InputDecoration(
        labelText: labelText,
        hintText: hintText,
        isDense: isDense,
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        labelStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: Color(0xFF475569),
        ),
        floatingLabelStyle: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: AppTheme.gsNavy,
        ),
        hintStyle: const TextStyle(
          fontSize: 13,
          color: Color(0xFF64748B),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.8),
        ),
      );
    }

    final bottomPad = responsiveSheetBottomPadding(context, extra: 20);
    return Theme(
      data: AppTheme.lightTheme,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: responsiveSheetMaxHeight(context, factor: 0.90),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, bottomPad),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _kBorder,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Edit clinic details',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('edit_clinic_name_field'),
                controller: _nameCtrl,
                style: inputStyle,
                cursorColor: AppTheme.gsNavy,
                scrollPadding: const EdgeInsets.only(bottom: 120),
                decoration: buildClinicInputDecoration(
                  labelText: 'Clinic Name *',
                  radius: 14,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('edit_clinic_location_field'),
                controller: _locCtrl,
                style: inputStyle,
                cursorColor: AppTheme.gsNavy,
                maxLines: 2,
                scrollPadding: const EdgeInsets.only(bottom: 120),
                decoration: buildClinicInputDecoration(
                  labelText: 'Complete Address / Location',
                  radius: 14,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('edit_clinic_city_field'),
                      controller: _cityCtrl,
                      style: inputStyle,
                      cursorColor: AppTheme.gsNavy,
                      scrollPadding: const EdgeInsets.only(bottom: 120),
                      decoration: buildClinicInputDecoration(
                        labelText: 'City',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('edit_clinic_district_field'),
                      controller: _districtCtrl,
                      style: inputStyle,
                      cursorColor: AppTheme.gsNavy,
                      scrollPadding: const EdgeInsets.only(bottom: 120),
                      decoration: buildClinicInputDecoration(
                        labelText: 'District',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      key: const Key('edit_clinic_state_field'),
                      controller: _stateCtrl,
                      style: inputStyle,
                      cursorColor: AppTheme.gsNavy,
                      scrollPadding: const EdgeInsets.only(bottom: 120),
                      decoration: buildClinicInputDecoration(
                        labelText: 'State',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 96,
                    child: TextField(
                      key: const Key('edit_clinic_pincode_field'),
                      controller: _pincodeCtrl,
                      style: inputStyle,
                      cursorColor: AppTheme.gsNavy,
                      keyboardType: TextInputType.number,
                      scrollPadding: const EdgeInsets.only(bottom: 120),
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      decoration: buildClinicInputDecoration(
                        labelText: 'Pincode',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 1,
                    child: TextField(
                      key: const Key('edit_clinic_country_field'),
                      controller: _countryCtrl,
                      style: inputStyle,
                      cursorColor: AppTheme.gsNavy,
                      scrollPadding: const EdgeInsets.only(bottom: 120),
                      decoration: buildClinicInputDecoration(
                        labelText: 'Country',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _kSurfaceBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.link_rounded, size: 16, color: AppTheme.gsNavy),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          ClinicDirectionsHelper.isGoogleMapsUrl(_placeId)
                              ? 'Google Maps link added: $_placeId'
                              : (ClinicDirectionsHelper.hasValidCoordinates(_latitude, _longitude)
                                  ? 'Pinned: ${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}'
                                  : 'No Google Maps / GMB link set yet'),
                          key: const Key('edit_clinic_coords_label'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('edit_clinic_open_map_picker_btn'),
                        onPressed: _isSaving ? null : _openIndiaLocationPicker,
                        icon: const Icon(Icons.add_link_rounded, size: 16),
                        label: Text(
                          ClinicDirectionsHelper.isGoogleMapsUrl(_placeId)
                              ? 'Change Google Maps Link'
                              : 'Add Google Maps Link',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.gsNavy,
                          side: const BorderSide(color: AppTheme.gsNavy),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      if (ClinicDirectionsHelper.isGoogleMapsUrl(_placeId) ||
                          ClinicDirectionsHelper.hasValidCoordinates(_latitude, _longitude) ||
                          _locCtrl.text.trim().isNotEmpty)
                        OutlinedButton.icon(
                          key: const Key('edit_clinic_open_google_maps_btn'),
                          onPressed: _isSaving
                              ? null
                              : () => ClinicDirectionsHelper.launchGoogleMaps(
                                    context: context,
                                    latitude: _latitude,
                                    longitude: _longitude,
                                    placeId: _placeId,
                                    clinicName: _nameCtrl.text.trim(),
                                    clinicAddress: _locCtrl.text.trim(),
                                    city: _cityCtrl.text.trim(),
                                    district: _districtCtrl.text.trim(),
                                    state: _stateCtrl.text.trim(),
                                    pincode: _pincodeCtrl.text.trim(),
                                  ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 15),
                          label: const Text(
                            'Open in Google Maps',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF1D4ED8),
                            side: const BorderSide(color: Color(0xFF93C5FD)),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Cover Photo Gallery Upload Section ──
            const Text(
              'Clinic Cover Photo',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: AppTheme.gsNavy,
              ),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Container(
                key: const Key('edit_clinic_cover_preview'),
                height: 152,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: _kSurfaceBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _kBorder),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_pickedBytes != null)
                      Image.memory(_pickedBytes!, fit: BoxFit.cover)
                    else if (!_removedExistingCover && _existingCoverBytes != null)
                      Image.memory(_existingCoverBytes!, fit: BoxFit.cover)
                    else if (!_removedExistingCover && _existingCoverUrl.isNotEmpty)
                      GsCachedNetworkImage(
                        imageUrl: _existingCoverUrl,
                        fit: BoxFit.cover,
                        cacheWidth: 800,
                        errorWidget: _buildCoverEmptyPlaceholder(),
                      )
                    else
                      _buildCoverEmptyPlaceholder(),
                    if (_pickedBytes != null)
                      Positioned(
                        left: 10,
                        top: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.gsNavy.withValues(alpha: 0.88),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'New photo selected',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (!_hasVisiblePhoto)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('edit_clinic_upload_cover_btn'),
                  onPressed: (_isPicking || _isSaving) ? null : _pickCoverPhoto,
                  icon: _isPicking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_photo_alternate_outlined, size: 18),
                  label: const Text(
                    'Upload Cover Photo',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: _kSoftBorder),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('edit_clinic_change_cover_btn'),
                      onPressed: (_isPicking || _isSaving) ? null : _pickCoverPhoto,
                      icon: const Icon(Icons.photo_library_outlined, size: 17),
                      label: const Text(
                        'Change Photo',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.gsNavy,
                        side: const BorderSide(color: _kSoftBorder),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('edit_clinic_remove_cover_btn'),
                      onPressed: _isSaving ? null : _removeCoverPhoto,
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: const Text(
                        'Remove Photo',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.gsRed,
                        side: const BorderSide(color: _kSoftRedBorder),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            if (_coverError != null) ...[
              const SizedBox(height: 8),
              Container(
                key: const Key('edit_clinic_cover_error'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: _kSoftRedBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _kSoftRedBorder),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded, size: 16, color: AppTheme.gsRed),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _coverError!,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.gsRed,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (widget.availableDepartments.isNotEmpty) ...[
              const SizedBox(height: 16),
              ClinicDepartmentSelector(
                allDepartments: widget.availableDepartments,
                selectedDepartmentIds: _selectedDepartmentIds,
                selectedDepartmentNames: _selectedDepartmentNames,
                onSelectionChanged: (ids, names) {
                  setState(() {
                    _selectedDepartmentIds = ids;
                    _selectedDepartmentNames = names;
                  });
                },
                enabled: !_isSaving,
                keyPrefix: 'edit_clinic',
                helperText: 'Search and select departments available at your clinic (A–Z)',
                listMaxHeight: 190,
              ),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const Key('save_clinic_details_button'),
                onPressed: _isSaving ? null : _handleSave,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _isSaving
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                          if (_statusMessage != null) ...[
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                _statusMessage!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      )
                    : const Text(
                        'Save Changes',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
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

  Widget _buildCoverEmptyPlaceholder() {
    return const Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.add_a_photo_outlined, size: 30, color: AppTheme.gsNavy),
        SizedBox(height: 6),
        Text(
          'No cover photo selected',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppTheme.gsNavy,
          ),
        ),
        SizedBox(height: 2),
        Text(
          'JPG, JPEG, PNG, or WebP · Max 5 MB',
          style: TextStyle(fontSize: 11.5, color: AppTheme.textMedium),
        ),
      ],
    );
  }
}

Future<void> showFeaturedClinicPlanSheet({
  required BuildContext context,
  required bool currentIsFeatured,
  required String currentPlan,
  required Future<void> Function(bool isFeatured, String plan) onUpdatePlan,
}) {
  const plans = [
    'Monthly Spotlight',
    'Quarterly Growth',
    'Annual Partner',
  ];
  String selectedPlan = plans.contains(currentPlan) ? currentPlan : plans.first;
  bool saving = false;

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: responsiveSheetMaxHeight(ctx, factor: 0.88)),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 16, 20, responsiveSheetBottomPadding(ctx, extra: 20)),
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _kSoftRedBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.star_rounded, color: AppTheme.gsRed),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Featured Clinic Plan',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                        Text(
                          'Priority placement on GS HEALTH discovery',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ...plans.map((p) {
                final chosen = p == selectedPlan;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    onTap: () => setModalState(() => selectedPlan = p),
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: chosen ? _kSoftNavy : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: chosen ? AppTheme.gsNavy : _kBorder,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            chosen
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            size: 18,
                            color: chosen ? AppTheme.gsNavy : AppTheme.textMuted,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              p,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (currentIsFeatured) ...[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: saving
                            ? null
                            : () async {
                                setModalState(() => saving = true);
                                await onUpdatePlan(false, '');
                                if (ctx.mounted) Navigator.pop(ctx);
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.gsRed,
                          side: const BorderSide(color: AppTheme.gsRed),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text(
                          'Pause Plan',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: ElevatedButton(
                      key: const Key('activate_featured_plan_button'),
                      onPressed: saving
                          ? null
                          : () async {
                              setModalState(() => saving = true);
                              await onUpdatePlan(true, selectedPlan);
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        currentIsFeatured
                            ? 'Update Plan'
                            : 'Activate Featured Plan',
                        style: const TextStyle(fontWeight: FontWeight.w800),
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
  );
}

Future<void> showAdvertiseOnGsHealthSheet({
  required BuildContext context,
  required String clinicName,
  required Future<void> Function({
    required String headline,
    required String audience,
    required String notes,
  }) onSubmit,
}) {
  final headlineCtrl = TextEditingController();
  final notesCtrl = TextEditingController();
  String audience = 'Patients & Doctors';
  bool submitting = false;

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: responsiveSheetMaxHeight(ctx, factor: 0.88)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            responsiveSheetBottomPadding(ctx, extra: 20),
          ),
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _kSoftNavy,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.campaign_outlined,
                      color: AppTheme.gsRed,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Advertise on GS HEALTH',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                        Text(
                          'Sponsored banner request for ${clinicName.trim().isNotEmpty ? clinicName.trim() : 'your clinic'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('advertise_headline_field'),
                controller: headlineCtrl,
                decoration: InputDecoration(
                  labelText: 'Campaign Headline *',
                  hintText: 'e.g. Digital Smile Design Camp',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Target Audience',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.gsNavy,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: ['Patients', 'Doctors', 'Patients & Doctors'].map((a) {
                  final sel = audience == a;
                  return ChoiceChip(
                    label: Text(a),
                    selected: sel,
                    selectedColor: AppTheme.gsNavy,
                    labelStyle: TextStyle(
                      color: sel ? Colors.white : AppTheme.gsNavy,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) => setModalState(() => audience = a),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: 'Offer / Notes (optional)',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  key: const Key('submit_advertise_request_button'),
                  onPressed: submitting
                      ? null
                      : () async {
                          final headline = headlineCtrl.text.trim();
                          if (headline.isEmpty) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text('Enter a campaign headline.'),
                              ),
                            );
                            return;
                          }
                          setModalState(() => submitting = true);
                          await onSubmit(
                            headline: headline,
                            audience: audience,
                            notes: notesCtrl.text.trim(),
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsRed,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Submit Banner Request',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    ),
  );
}

@visibleForTesting
Future<bool> Function(Uri uri)? debugClinicReferralCallOverride;

Future<bool> launchClinicReferralPhoneCall(BuildContext context, String rawPhone) async {
  final sanitized = rawPhone.trim().replaceAll(RegExp(r'[^0-9+]'), '');
  if (sanitized.replaceAll('+', '').length < 7) return false;
  final uri = Uri(scheme: 'tel', path: sanitized);

  final override = debugClinicReferralCallOverride;
  if (override != null) {
    return override(uri);
  }

  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Contact number: $sanitized'),
          backgroundColor: AppTheme.gsNavy,
        ),
      );
    }
    return launched;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Contact number: $sanitized'),
          backgroundColor: AppTheme.gsNavy,
        ),
      );
    }
    return false;
  }
}

({Color bg, Color fg}) _referrerTypeBadgeColors(String type) {
  switch (type.trim().toLowerCase()) {
    case 'doctor':
      return (bg: const Color(0x14012A58), fg: AppTheme.gsNavy);
    case 'clinic':
      return (bg: const Color(0xFFECFDF5), fg: const Color(0xFF047857));
    case 'patient':
      return (bg: const Color(0xFFE0F2FE), fg: const Color(0xFF0369A1));
    default:
      return (bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
  }
}

bool _isOutgoingClinicReferral(
  PatientReferral ref, {
  String clinicId = '',
  String clinicName = '',
}) {
  final dir = ref.direction.trim().toLowerCase();
  if (dir == 'outgoing') return true;
  if (dir == 'incoming') return false;
  final cleanId = clinicId.trim().toLowerCase();
  if (cleanId.isNotEmpty) {
    if (ref.referringClinicId.trim().toLowerCase() == cleanId) return true;
    if (ref.referrerPatientId.trim().toLowerCase() == cleanId) return true;
  }
  final cleanName = clinicName.trim().toLowerCase();
  if (cleanName.isNotEmpty &&
      ref.normalizedReferrerType.toLowerCase() == 'clinic' &&
      ref.displayReferrerName.trim().toLowerCase() == cleanName) {
    return true;
  }
  return false;
}

PatientReferral _copyReferralWithStatus(PatientReferral ref, String nextStatus) {
  return PatientReferral(
    id: ref.id,
    referrerPatientId: ref.referrerPatientId,
    referrerPatientName: ref.referrerPatientName,
    referrerPatientPhone: ref.referrerPatientPhone,
    referrerPatientEmail: ref.referrerPatientEmail,
    referrerType: ref.referrerType,
    referrerClinicName: ref.referrerClinicName,
    referrerSpecialty: ref.referrerSpecialty,
    destinationClinicAddress: ref.destinationClinicAddress,
    destinationClinicPhone: ref.destinationClinicPhone,
    referredPatientId: ref.referredPatientId,
    referredPatientName: ref.referredPatientName,
    referredPatientMobile: ref.referredPatientMobile,
    referredPatientEmail: ref.referredPatientEmail,
    referredPatientAge: ref.referredPatientAge,
    referredPatientGender: ref.referredPatientGender,
    referredPatientCity: ref.referredPatientCity,
    referredPatientPincode: ref.referredPatientPincode,
    referredPatientLocation: ref.referredPatientLocation,
    requiredSpecialist: ref.requiredSpecialist,
    clinicalComplaint: ref.clinicalComplaint,
    referralReason: ref.referralReason,
    notes: ref.notes,
    direction: ref.direction,
    destinationType: ref.destinationType,
    referringClinicId: ref.referringClinicId,
    doctorId: ref.doctorId,
    clinicId: ref.clinicId,
    doctorName: ref.doctorName,
    doctorSpecialty: ref.doctorSpecialty,
    doctorClinicName: ref.doctorClinicName,
    doctorLocation: ref.doctorLocation,
    doctorCity: ref.doctorCity,
    doctorPincode: ref.doctorPincode,
    doctorPhone: ref.doctorPhone,
    doctorLanguages: ref.doctorLanguages,
    referredPatientAccountDeleted: ref.referredPatientAccountDeleted,
    doctorAccountDeleted: ref.doctorAccountDeleted,
    referrerAccountDeleted: ref.referrerAccountDeleted,
    status: nextStatus,
    referralDate: ref.referralDate,
  );
}

class _ClinicPatientReferralsSection extends StatelessWidget {
  final String clinicName;
  final List<PatientReferral> referrals;
  final int referralsCount;
  final VoidCallback onOpenReferrals;
  final VoidCallback? onReferPatient;

  const _ClinicPatientReferralsSection({
    required this.clinicName,
    required this.referrals,
    required this.referralsCount,
    required this.onOpenReferrals,
    this.onReferPatient,
  });

  @override
  Widget build(BuildContext context) {
    final sorted = List<PatientReferral>.from(referrals)
      ..sort((a, b) => b.referralDate.compareTo(a.referralDate));
    final latestTwo = sorted.take(2).toList();
    final incomingCount = sorted
        .where((r) => !_isOutgoingClinicReferral(r, clinicName: clinicName))
        .length;
    final outgoingCount = sorted
        .where((r) => _isOutgoingClinicReferral(r, clinicName: clinicName))
        .length;

    return Container(
      key: const Key('clinic_dashboard_patient_referrals_section'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _kBorder),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A012A58),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('clinic_patient_referrals_card'),
            onTap: onOpenReferrals,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _kSoftNavy,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.medical_information_outlined,
                      size: 20,
                      color: AppTheme.gsNavy,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Flexible(
                              child: Text(
                                'Patient Referrals',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.gsNavy,
                                ),
                              ),
                            ),
                            if (referralsCount > 0) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.gsRed,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '$referralsCount',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Incoming ($incomingCount) · Outgoing ($outgoingCount)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    key: const Key('clinic_dashboard_view_all_referrals_btn'),
                    onPressed: onOpenReferrals,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'View All',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (onReferPatient != null) ...[
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const Key('clinic_dashboard_refer_patient_btn'),
                onPressed: onReferPatient,
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                label: const Text(
                  'Refer Patient',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (latestTwo.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kSurfaceBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kBorder),
              ),
              child: const Text(
                'No referral records yet. Tap Refer Patient to refer an authorized patient to a clinic or specialist.',
                style: TextStyle(fontSize: 12, color: AppTheme.textMedium),
              ),
            )
          else
            Column(
              children: latestTwo.map((ref) {
                final isOutgoing =
                    _isOutgoingClinicReferral(ref, clinicName: clinicName);
                final statusLower = ref.status.trim().toLowerCase();
                final isRejected =
                    statusLower == 'rejected' || statusLower == 'declined';
                final isAccepted =
                    statusLower == 'accepted' || statusLower == 'completed';
                final dt = ref.referralDate;
                final dateStr =
                    '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
                final targetLabel = isOutgoing
                    ? (ref.destinationType == 'clinic' ||
                            ref.doctorName.trim().isEmpty
                        ? (ref.doctorClinicName.trim().isNotEmpty
                            ? ref.doctorClinicName.trim()
                            : 'Destination Clinic')
                        : ref.doctorName.trim())
                    : ref.displayReferrerName;
                final refType = ref.normalizedReferrerType;
                final typeColors = _referrerTypeBadgeColors(refType);
                final reasonText = ref.referralReason.trim().isNotEmpty
                    ? ref.referralReason.trim()
                    : ref.clinicalComplaint.trim();

                return InkWell(
                  key: Key('clinic_dashboard_referral_preview_${ref.id}'),
                  onTap: () => showClinicReferralDetailsSheet(
                    context: context,
                    clinicName: clinicName,
                    ref: ref,
                    isOutgoing: isOutgoing,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _kSurfaceBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _kBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isOutgoing
                                    ? const Color(0xFFE0F2FE)
                                    : const Color(0xFFECFDF5),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                isOutgoing ? 'Outgoing' : 'Incoming',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: isOutgoing
                                      ? const Color(0xFF0369A1)
                                      : const Color(0xFF047857),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Patient: ${ref.referredPatientName}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.gsNavy,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              flex: 0,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: isRejected
                                      ? _kSoftRedBg
                                      : isAccepted
                                          ? const Color(0xFFECFDF5)
                                          : _kSoftNavy,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  ref.status,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: isRejected
                                        ? AppTheme.gsRed
                                        : isAccepted
                                            ? const Color(0xFF047857)
                                            : AppTheme.gsNavy,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              key: Key('clinic_preview_delete_referral_${ref.id}'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: () async {
                                final confirmed = await showDialog<bool>(
                                  context: context,
                                  builder: (dialogCtx) => AlertDialog(
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                                    title: const Text(
                                      'Delete Referral?',
                                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                                    ),
                                    content: Text(
                                      'Permanently delete the referral for ${ref.referredPatientName}? This cannot be undone.',
                                      style: const TextStyle(fontSize: 13.5, color: Color(0xFF475569), height: 1.4),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.of(dialogCtx).pop(false),
                                        child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.gsNavy)),
                                      ),
                                      ElevatedButton(
                                        key: Key('confirm_delete_clinic_preview_referral_${ref.id}'),
                                        onPressed: () => Navigator.of(dialogCtx).pop(true),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppTheme.gsRed,
                                          foregroundColor: Colors.white,
                                          elevation: 0,
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                        child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.w700)),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirmed != true) return;
                                final ok = await PatientProblemService().deletePatientReferral(ref.id);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(ok ? 'Referral permanently deleted.' : 'Could not delete referral.'),
                                      backgroundColor: ok ? AppTheme.gsNavy : AppTheme.gsRed,
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                              child: const Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(Icons.delete_outline_rounded, size: 16, color: AppTheme.gsRed),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        if (!isOutgoing) ...[
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: typeColors.bg,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  refType,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: typeColors.fg,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Referred By: $targetLabel',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textDark,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Referrer Phone: ${ref.displayReferrerPhone} · $dateStr',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppTheme.textMedium,
                                  ),
                                ),
                              ),
                              if (ref.hasCallableReferrerPhone)
                                InkWell(
                                  key: Key('clinic_preview_call_referrer_${ref.id}'),
                                  onTap: () => launchClinicReferralPhoneCall(
                                    context,
                                    ref.referrerPatientPhone,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFECFDF5),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.call_rounded, size: 12, color: Color(0xFF047857)),
                                        SizedBox(width: 3),
                                        Text(
                                          'Call',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF047857),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ] else
                          Text(
                            'To: $targetLabel · $dateStr',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textMedium,
                            ),
                          ),
                        if (reasonText.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            'Reason: $reasonText',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

Future<void> showClinicReferralsSheet({
  required BuildContext context,
  required String clinicName,
  String clinicId = '',
  required List<PatientReferral> referrals,
  required VoidCallback onOpenReferralDirectory,
  VoidCallback? onReferPatient,
  Future<bool> Function(String referralId)? onAcceptReferral,
  Future<bool> Function(String referralId)? onRejectReferral,
}) {
  final List<PatientReferral> localRefs = List<PatientReferral>.from(referrals)
    ..sort((a, b) => b.referralDate.compareTo(a.referralDate));
  final Set<String> updatingIds = {};
  String directionFilter = 'All'; // All | Incoming | Outgoing
  String statusFilter = 'All'; // All | Pending | Accepted | Rejected | Completed
  String searchQuery = '';

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        final q = searchQuery.trim().toLowerCase();
        final filtered = localRefs.where((ref) {
          final isOutgoing = _isOutgoingClinicReferral(
            ref,
            clinicId: clinicId,
            clinicName: clinicName,
          );
          if (directionFilter == 'Incoming' && isOutgoing) return false;
          if (directionFilter == 'Outgoing' && !isOutgoing) return false;

          final st = ref.status.trim().toLowerCase();
          if (statusFilter != 'All') {
            final wanted = statusFilter.toLowerCase();
            if (wanted == 'pending') {
              if (st != 'pending' && st != 'new') return false;
            } else if (wanted == 'rejected') {
              if (st != 'rejected' && st != 'declined') return false;
            } else if (st != wanted) {
              return false;
            }
          }

          if (q.isNotEmpty) {
            if (!DoctorSearchHelper.matchesReferralModel(ref, searchQuery)) {
              return false;
            }
          }
          return true;
        }).toList();

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.88,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
              child: Column(
                key: const Key('clinic_referrals_full_sheet'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _kBorder,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Patient referrals',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                            Text(
                              clinicName.trim().isNotEmpty
                                  ? 'Incoming & outgoing referrals · $clinicName'
                                  : 'Incoming & outgoing clinic referrals',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (onReferPatient != null) ...[
                        ElevatedButton.icon(
                          key: const Key('clinic_referrals_sheet_refer_btn'),
                          onPressed: () {
                            Navigator.pop(ctx);
                            onReferPatient();
                          },
                          icon: const Icon(Icons.person_add_alt_1_rounded, size: 15),
                          label: const Text('Refer', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          onOpenReferralDirectory();
                        },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          'All Tracker',
                          style: TextStyle(
                            color: AppTheme.gsNavy,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Search field
                  TextField(
                    key: const Key('clinic_referrals_search_input'),
                    onChanged: (val) => setModalState(() => searchQuery = val),
                    decoration: InputDecoration(
                      hintText: 'Search by patient, clinic, doctor, or reason',
                      hintStyle: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                      prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.gsNavy),
                      isDense: true,
                      filled: true,
                      fillColor: _kSurfaceBg,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: _kBorder),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: _kBorder),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Direction tabs: All / Incoming / Outgoing
                  Row(
                    children: ['All', 'Incoming', 'Outgoing'].map((tab) {
                      final selected = directionFilter == tab;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(right: tab == 'Outgoing' ? 0 : 6),
                          child: InkWell(
                            key: Key('clinic_referrals_tab_${tab.toLowerCase()}'),
                            onTap: () => setModalState(() => directionFilter = tab),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: selected ? AppTheme.gsNavy : _kSurfaceBg,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: selected ? AppTheme.gsNavy : _kBorder,
                                ),
                              ),
                              child: Text(
                                tab,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: selected ? Colors.white : AppTheme.gsNavy,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  // Status filter chips
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: ['All', 'Pending', 'Accepted', 'Rejected', 'Completed'].map((st) {
                        final selected = statusFilter == st;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: Key('clinic_referrals_status_${st.toLowerCase()}'),
                            label: Text(st, style: const TextStyle(fontSize: 11.5)),
                            selected: selected,
                            onSelected: (_) => setModalState(() => statusFilter = st),
                            selectedColor: _kSoftNavy,
                            labelStyle: TextStyle(
                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              color: AppTheme.gsNavy,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (filtered.isEmpty)
                    _ClinicEmptyCard(
                      icon: Icons.medical_information_outlined,
                      title: localRefs.isEmpty
                          ? 'No referrals yet'
                          : 'No matching referrals',
                      subtitle: localRefs.isEmpty
                          ? 'Incoming referrals from clinics/doctors and your outgoing patient referrals will appear here.'
                          : 'Try adjusting your search or filter selections.',
                    )
                  else
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        itemBuilder: (_, idx) {
                          final ref = filtered[idx];
                          final isOutgoing = _isOutgoingClinicReferral(
                            ref,
                            clinicId: clinicId,
                            clinicName: clinicName,
                          );
                          final statusLower = ref.status.trim().toLowerCase();
                          final isPending = statusLower == 'pending' || statusLower == 'new';
                          final isAccepted = statusLower == 'accepted' || statusLower == 'completed';
                          final isRejected = statusLower == 'rejected' || statusLower == 'declined';
                          final shortRefId = ref.id.length > 8 ? ref.id.substring(0, 8).toUpperCase() : ref.id;
                          final dt = ref.referralDate;
                          final dateStr = '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
                          final timeStr = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

                          final referrerDisplay = ref.displayReferrerName;
                          final referrerPhoneDisplay = ref.displayReferrerPhone != 'Not Available'
                              ? ref.displayReferrerPhone
                              : '';
                          final reasonText = ref.referralReason.trim().isNotEmpty
                              ? ref.referralReason.trim()
                              : ref.clinicalComplaint.trim();

                          return Container(
                            key: Key('clinic_referral_card_${ref.id}'),
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: _kSurfaceBg,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: _kBorder),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isOutgoing
                                            ? const Color(0xFFE0F2FE)
                                            : const Color(0xFFECFDF5),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        isOutgoing ? 'Outgoing' : 'Incoming',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: isOutgoing
                                              ? const Color(0xFF0369A1)
                                              : const Color(0xFF047857),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        ref.referredPatientName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.gsNavy,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      flex: 0,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isRejected
                                              ? _kSoftRedBg
                                              : isAccepted
                                                  ? const Color(0xFFECFDF5)
                                                  : _kSoftNavy,
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          ref.status,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: isRejected
                                                ? AppTheme.gsRed
                                                : isAccepted
                                                    ? const Color(0xFF047857)
                                                    : AppTheme.gsNavy,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  'Ref #$shortRefId · $dateStr $timeStr${ref.referredPatientMobile.isNotEmpty ? ' · +91 ${ref.referredPatientMobile}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppTheme.textMedium,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                if (isOutgoing)
                                  Text(
                                    ref.destinationType == 'clinic' || ref.doctorName.trim().isEmpty
                                        ? 'To Clinic: ${ref.doctorClinicName.isNotEmpty ? ref.doctorClinicName : 'Destination Clinic'}'
                                        : 'To Doctor: ${ref.doctorName} · ${ref.requiredSpecialist}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.textDark,
                                    ),
                                  )
                                else ...[
                                  Text(
                                    '${ref.doctorName.trim().isNotEmpty ? ref.doctorName : (ref.doctorClinicName.trim().isNotEmpty ? ref.doctorClinicName : clinicName)} · ${ref.requiredSpecialist}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.textDark,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: _kBorder),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'Referred By: $referrerDisplay',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: AppTheme.gsNavy,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Builder(
                                              builder: (_) {
                                                final rType = ref.normalizedReferrerType;
                                                final c = _referrerTypeBadgeColors(rType);
                                                return Container(
                                                  key: Key('clinic_referral_card_type_${ref.id}'),
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: c.bg,
                                                    borderRadius: BorderRadius.circular(999),
                                                  ),
                                                  child: Text(
                                                    rType,
                                                    style: TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: c.fg,
                                                    ),
                                                  ),
                                                );
                                              },
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 5),
                                        Row(
                                          children: [
                                            const Icon(Icons.phone_outlined, size: 14, color: AppTheme.textMedium),
                                            const SizedBox(width: 5),
                                            Expanded(
                                              child: SingleLinePhoneText(
                                                referrerPhoneDisplay.isNotEmpty ? referrerPhoneDisplay : 'Not Available',
                                                label: 'Referrer Phone: ',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppTheme.textDark,
                                                ),
                                              ),
                                            ),
                                            if (ref.hasCallableReferrerPhone) ...[
                                              const SizedBox(width: 6),
                                              InkWell(
                                                key: Key('clinic_referral_card_call_${ref.id}'),
                                                onTap: () => launchClinicReferralPhoneCall(
                                                  ctx,
                                                  ref.referrerPatientPhone,
                                                ),
                                                borderRadius: BorderRadius.circular(8),
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFECFDF5),
                                                    borderRadius: BorderRadius.circular(8),
                                                    border: Border.all(color: const Color(0xFFA7F3D0)),
                                                  ),
                                                  child: const Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(Icons.call_rounded, size: 13, color: Color(0xFF047857)),
                                                      SizedBox(width: 4),
                                                      Text(
                                                        'Call',
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          fontWeight: FontWeight.w700,
                                                          color: Color(0xFF047857),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 5),
                                Text(
                                  'Reason: ${reasonText.isNotEmpty ? reasonText : 'Not Available'}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textMedium,
                                  ),
                                ),
                                if (ref.hasPreferredSlot) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: AppTheme.gsNavy.withValues(alpha: 0.06),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.18)),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.schedule_rounded, size: 13.5, color: AppTheme.gsNavy),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            'Preferred Slot: ${ref.displayPreferredSlot}',
                                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                if (ref.notes.trim().isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    'Notes: ${ref.notes.trim()}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.textMuted,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Flexible(
                                      child: TextButton.icon(
                                        key: Key('clinic_referral_card_delete_${ref.id}'),
                                        onPressed: () async {
                                          final confirmed = await showDialog<bool>(
                                            context: ctx,
                                            builder: (dialogCtx) => AlertDialog(
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                                              title: const Text(
                                                'Delete Referral?',
                                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                                              ),
                                              content: Text(
                                                'Permanently delete the referral for ${ref.referredPatientName}? This cannot be undone.',
                                                style: const TextStyle(fontSize: 13.5, color: Color(0xFF475569), height: 1.4),
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.of(dialogCtx).pop(false),
                                                  child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.gsNavy)),
                                                ),
                                                ElevatedButton(
                                                  key: Key('confirm_delete_clinic_referral_${ref.id}'),
                                                  onPressed: () => Navigator.of(dialogCtx).pop(true),
                                                  style: ElevatedButton.styleFrom(
                                                    backgroundColor: AppTheme.gsRed,
                                                    foregroundColor: Colors.white,
                                                    elevation: 0,
                                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                                  ),
                                                  child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.w700)),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (confirmed != true) return;
                                          final ok = await PatientProblemService().deletePatientReferral(ref.id);
                                          if (ok && ctx.mounted) {
                                            setModalState(() {
                                              localRefs.removeWhere((r) => r.id == ref.id);
                                            });
                                          }
                                          if (ctx.mounted) {
                                            ScaffoldMessenger.of(ctx).showSnackBar(
                                              SnackBar(
                                                content: Text(ok ? 'Referral permanently deleted.' : 'Could not delete referral.'),
                                                backgroundColor: ok ? AppTheme.gsNavy : AppTheme.gsRed,
                                                behavior: SnackBarBehavior.floating,
                                              ),
                                            );
                                          }
                                        },
                                        icon: const Icon(Icons.delete_outline_rounded, size: 15),
                                        label: const Text(
                                          'Delete',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                        ),
                                        style: TextButton.styleFrom(
                                          foregroundColor: AppTheme.gsRed,
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: TextButton.icon(
                                        key: Key('clinic_referral_card_details_${ref.id}'),
                                        onPressed: () => showClinicReferralDetailsSheet(
                                          context: ctx,
                                          clinicName: clinicName,
                                          ref: ref,
                                          isOutgoing: isOutgoing,
                                          onAcceptReferral: (!isOutgoing && isPending && onAcceptReferral != null)
                                              ? () async {
                                                  final ok = await onAcceptReferral(ref.id);
                                                  if (ok && ctx.mounted) {
                                                    setModalState(() {
                                                      final orig = localRefs.indexWhere((r) => r.id == ref.id);
                                                      if (orig != -1) {
                                                        localRefs[orig] = _copyReferralWithStatus(ref, 'Accepted');
                                                      }
                                                    });
                                                  }
                                                  return ok;
                                                }
                                              : null,
                                          onRejectReferral: (!isOutgoing && isPending && onRejectReferral != null)
                                              ? () async {
                                                  final ok = await onRejectReferral(ref.id);
                                                  if (ok && ctx.mounted) {
                                                    setModalState(() {
                                                      final orig = localRefs.indexWhere((r) => r.id == ref.id);
                                                      if (orig != -1) {
                                                        localRefs[orig] = _copyReferralWithStatus(ref, 'Rejected');
                                                      }
                                                    });
                                                  }
                                                  return ok;
                                                }
                                              : null,
                                        ),
                                        icon: const Icon(Icons.visibility_outlined, size: 15),
                                        label: const Text(
                                          'View Details',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                        ),
                                        style: TextButton.styleFrom(
                                          foregroundColor: AppTheme.gsNavy,
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (!isOutgoing &&
                                    isPending &&
                                    !isAccepted &&
                                    !isRejected &&
                                    (onAcceptReferral != null || onRejectReferral != null)) ...[
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      if (onRejectReferral != null)
                                        Expanded(
                                          child: OutlinedButton(
                                            key: Key('clinic_referral_decline_${ref.id}'),
                                            onPressed: updatingIds.contains(ref.id)
                                                ? null
                                                : () async {
                                                    setModalState(() => updatingIds.add(ref.id));
                                                    final ok = await onRejectReferral(ref.id);
                                                    if (!ctx.mounted) return;
                                                    setModalState(() {
                                                      updatingIds.remove(ref.id);
                                                      if (ok) {
                                                        final originalIdx = localRefs.indexWhere((r) => r.id == ref.id);
                                                        if (originalIdx != -1) {
                                                          localRefs[originalIdx] = _copyReferralWithStatus(ref, 'Rejected');
                                                        }
                                                      }
                                                    });
                                                  },
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: AppTheme.gsRed,
                                              side: const BorderSide(color: _kSoftRedBorder),
                                              padding: const EdgeInsets.symmetric(vertical: 8),
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                            ),
                                            child: const Text('Decline', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                          ),
                                        ),
                                      if (onAcceptReferral != null && onRejectReferral != null) const SizedBox(width: 8),
                                      if (onAcceptReferral != null)
                                        Expanded(
                                          child: ElevatedButton(
                                            key: Key('clinic_referral_accept_${ref.id}'),
                                            onPressed: updatingIds.contains(ref.id)
                                                ? null
                                                : () async {
                                                    setModalState(() => updatingIds.add(ref.id));
                                                    final ok = await onAcceptReferral(ref.id);
                                                    if (!ctx.mounted) return;
                                                    setModalState(() {
                                                      updatingIds.remove(ref.id);
                                                      if (ok) {
                                                        final originalIdx = localRefs.indexWhere((r) => r.id == ref.id);
                                                        if (originalIdx != -1) {
                                                          localRefs[originalIdx] = _copyReferralWithStatus(ref, 'Accepted');
                                                        }
                                                      }
                                                    });
                                                    if (!ok) {
                                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                                        SnackBar(
                                                          content: Text(
                                                            PatientProblemService().lastReferralAcceptError ??
                                                                'Could not accept referral. Preferred slot may no longer be available.',
                                                          ),
                                                          backgroundColor: AppTheme.gsRed,
                                                          behavior: SnackBarBehavior.floating,
                                                        ),
                                                      );
                                                    }
                                                  },
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: AppTheme.gsNavy,
                                              foregroundColor: Colors.white,
                                              elevation: 0,
                                              padding: const EdgeInsets.symmetric(vertical: 8),
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                            ),
                                            child: const Text('Accept', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

Future<void> showClinicReferralDetailsSheet({
  required BuildContext context,
  required String clinicName,
  required PatientReferral ref,
  required bool isOutgoing,
  Future<bool> Function()? onAcceptReferral,
  Future<bool> Function()? onRejectReferral,
}) {
  final dt = ref.referralDate;
  final dateStr =
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} · ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  final refType = ref.normalizedReferrerType;
  final typeColors = _referrerTypeBadgeColors(refType);
  final reasonText = ref.referralReason.trim().isNotEmpty
      ? ref.referralReason.trim()
      : (ref.clinicalComplaint.trim().isNotEmpty ? ref.clinicalComplaint.trim() : 'Not Available');
  final destinationClinicTitle = ref.doctorClinicName.trim().isNotEmpty
      ? ref.doctorClinicName.trim()
      : (clinicName.trim().isNotEmpty ? clinicName.trim() : 'Not Available');
  final hasAssignedDoctor = ref.doctorName.trim().isNotEmpty &&
      ref.doctorName.trim().toLowerCase() != destinationClinicTitle.toLowerCase() &&
      !ref.doctorName.trim().toLowerCase().startsWith('any ');

  bool isUpdating = false;
  String currentStatus = ref.status;

  Widget buildSectionCard({
    required Key cardKey,
    required IconData icon,
    required String title,
    required List<Widget> children,
  }) {
    return Container(
      key: cardKey,
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kSurfaceBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: AppTheme.gsNavy),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.gsNavy,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 14, color: _kBorder),
          ...children,
        ],
      ),
    );
  }

  Widget buildDetailRow(String label, String value, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textMuted,
              ),
            ),
          ),
          Expanded(
            child: SingleLinePhoneText.looksLikePhoneNumber(value)
                ? SingleLinePhoneText(
                    value.trim(),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textDark,
                    ),
                  )
                : Text(
                    value.trim().isNotEmpty ? value.trim() : 'Not Available',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textDark,
                    ),
                  ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 6),
            trailing,
          ],
        ],
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDetailsState) {
        final stLower = currentStatus.trim().toLowerCase();
        final isPending = stLower == 'pending' || stLower == 'new';
        final isRejected = stLower == 'rejected' || stLower == 'declined';
        final isAccepted = stLower == 'accepted' || stLower == 'completed';

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.88,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
              child: Column(
                key: const Key('clinic_referral_details_sheet'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _kBorder,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Referral Details',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                            Text(
                              '${ref.displayReferralId} · $dateStr',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: isRejected
                              ? _kSoftRedBg
                              : isAccepted
                                  ? const Color(0xFFECFDF5)
                                  : _kSoftNavy,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          currentStatus,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: isRejected
                                ? AppTheme.gsRed
                                : isAccepted
                                    ? const Color(0xFF047857)
                                    : AppTheme.gsNavy,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded, color: AppTheme.textMedium),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Patient Information
                          buildSectionCard(
                            cardKey: const Key('clinic_referral_details_patient_card'),
                            icon: Icons.person_outline_rounded,
                            title: 'Patient Information',
                            children: [
                              buildDetailRow('Patient Name', ref.referredPatientName),
                              buildDetailRow(
                                'Phone Number',
                                ref.displayPatientPhone,
                                trailing: ref.hasCallablePatientPhone
                                    ? InkWell(
                                        key: const Key('clinic_referral_details_call_patient_btn'),
                                        onTap: () => launchClinicReferralPhoneCall(
                                          ctx,
                                          ref.referredPatientMobile,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFECFDF5),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: const Color(0xFFA7F3D0)),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.call_rounded, size: 13, color: Color(0xFF047857)),
                                              SizedBox(width: 4),
                                              Text(
                                                'Call',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF047857),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      )
                                    : null,
                              ),
                              if ((ref.referredPatientId ?? '').trim().isNotEmpty)
                                buildDetailRow('Patient ID', ref.referredPatientId!.trim()),
                              if (ref.referredPatientAge.trim().isNotEmpty &&
                                  ref.referredPatientAge.trim().toLowerCase() != 'not specified')
                                buildDetailRow('Age', ref.referredPatientAge.trim()),
                              if (ref.referredPatientGender.trim().isNotEmpty &&
                                  ref.referredPatientGender.trim().toLowerCase() != 'not specified')
                                buildDetailRow('Gender', ref.referredPatientGender.trim()),
                              if (ref.referredPatientCity.trim().isNotEmpty &&
                                  ref.referredPatientCity.trim().toLowerCase() != 'not specified')
                                buildDetailRow('City / Location', ref.referredPatientCity.trim()),
                            ],
                          ),

                          // 2. Original Referring Source & Doctor/Clinic Details
                          buildSectionCard(
                            cardKey: const Key('clinic_referral_details_referrer_card'),
                            icon: Icons.how_to_reg_outlined,
                            title: 'Referring Source Information',
                            children: [
                              buildDetailRow(
                                'Referred By',
                                ref.displayReferrerName,
                                trailing: Container(
                                  key: const Key('clinic_referral_details_referrer_type'),
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: typeColors.bg,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    refType,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: typeColors.fg,
                                    ),
                                  ),
                                ),
                              ),
                              buildDetailRow(
                                'Referrer Phone',
                                ref.displayReferrerPhone,
                                trailing: ref.hasCallableReferrerPhone
                                    ? InkWell(
                                        key: const Key('clinic_referral_details_call_referrer_btn'),
                                        onTap: () => launchClinicReferralPhoneCall(
                                          ctx,
                                          ref.referrerPatientPhone,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFECFDF5),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: const Color(0xFFA7F3D0)),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.call_rounded, size: 13, color: Color(0xFF047857)),
                                              SizedBox(width: 4),
                                              Text(
                                                'Call',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF047857),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      )
                                    : null,
                              ),
                              if (ref.referrerClinicName.trim().isNotEmpty && refType == 'Doctor')
                                buildDetailRow('Referring Clinic', ref.referrerClinicName.trim()),
                              if (ref.referrerSpecialty.trim().isNotEmpty && refType == 'Doctor')
                                buildDetailRow('Doctor Speciality', ref.referrerSpecialty.trim()),
                              if (ref.referrerPatientEmail.trim().isNotEmpty)
                                buildDetailRow('Referrer Email', ref.referrerPatientEmail.trim()),
                            ],
                          ),

                          // 3. Destination Clinic Information
                          buildSectionCard(
                            cardKey: const Key('clinic_referral_details_destination_card'),
                            icon: Icons.local_hospital_outlined,
                            title: 'Destination Clinic Details',
                            children: [
                              buildDetailRow('Destination Clinic', destinationClinicTitle),
                              buildDetailRow(
                                'Clinic Address',
                                ref.effectiveDestinationClinicAddress.isNotEmpty
                                    ? ref.effectiveDestinationClinicAddress
                                    : 'Clinic Address Not Available',
                              ),
                              if (ref.destinationClinicBuildingStreet.trim().isNotEmpty)
                                buildDetailRow('Building / Street', ref.destinationClinicBuildingStreet.trim()),
                              if (ref.destinationClinicAreaLocality.trim().isNotEmpty)
                                buildDetailRow('Area / Locality', ref.destinationClinicAreaLocality.trim()),
                              if (ref.destinationClinicCity.trim().isNotEmpty)
                                buildDetailRow('City', ref.destinationClinicCity.trim()),
                              if (ref.destinationClinicDistrict.trim().isNotEmpty)
                                buildDetailRow('District', ref.destinationClinicDistrict.trim()),
                              if (ref.destinationClinicState.trim().isNotEmpty)
                                buildDetailRow('State', ref.destinationClinicState.trim()),
                              if (ref.destinationClinicPincode.trim().isNotEmpty)
                                buildDetailRow('Pincode', ref.destinationClinicPincode.trim()),
                              buildDetailRow(
                                'Clinic Contact',
                                ref.destinationClinicPhone.trim().isNotEmpty
                                    ? ref.destinationClinicPhone.trim()
                                    : 'Not Available',
                                trailing: ref.hasCallableClinicPhone
                                    ? InkWell(
                                        onTap: () => launchClinicReferralPhoneCall(ctx, ref.destinationClinicPhone),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFECFDF5),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: const Color(0xFFA7F3D0)),
                                          ),
                                          child: const Text(
                                            'Call Clinic',
                                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF047857)),
                                          ),
                                        ),
                                      )
                                    : null,
                              ),
                              if (hasAssignedDoctor)
                                buildDetailRow(
                                  'Receiving Doctor',
                                  '${ref.doctorName.trim()} (${ref.doctorSpecialty.isNotEmpty ? ref.doctorSpecialty : ref.requiredSpecialist})',
                                ),
                              if (ref.destinationClinicMapsUrl.isNotEmpty ||
                                  ref.hasDestinationClinicCoords ||
                                  ref.effectiveDestinationClinicAddress.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: OutlinedButton.icon(
                                    onPressed: () => ClinicDirectionsHelper.launchGoogleMaps(
                                      context: ctx,
                                      latitude: ref.destinationClinicLatitude,
                                      longitude: ref.destinationClinicLongitude,
                                      mapsUrl: ref.destinationClinicMapsUrl,
                                      placeId: ref.destinationClinicPlaceId,
                                      clinicName: destinationClinicTitle,
                                      clinicAddress: ref.effectiveDestinationClinicAddress,
                                      city: ref.destinationClinicCity,
                                      district: ref.destinationClinicDistrict,
                                      state: ref.destinationClinicState,
                                      pincode: ref.destinationClinicPincode,
                                    ),
                                    icon: const Icon(Icons.map_outlined, size: 15),
                                    label: const Text('Open in Maps', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppTheme.gsNavy,
                                      side: const BorderSide(color: AppTheme.gsNavy),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      minimumSize: const Size(0, 32),
                                    ),
                                  ),
                                ),
                            ],
                          ),

                          // 4. Referral Reason, Notes & Status
                          buildSectionCard(
                            cardKey: const Key('clinic_referral_details_summary_card'),
                            icon: Icons.description_outlined,
                            title: 'Clinical Notes & Status',
                            children: [
                              buildDetailRow('Referral Reason', reasonText),
                              if (ref.notes.trim().isNotEmpty)
                                buildDetailRow('Notes', ref.notes.trim()),
                              buildDetailRow('Referral Date', dateStr),
                              buildDetailRow('Current Status', currentStatus),
                            ],
                          ),

                          // 5. WhatsApp Notification Status
                          buildSectionCard(
                            cardKey: const Key('clinic_referral_details_whatsapp_card'),
                            icon: Icons.chat_outlined,
                            title: 'WhatsApp Notification Status',
                            children: [
                              buildDetailRow('Status', ref.displayWhatsAppStatusLabel),
                              buildDetailRow(
                                'Recipient Number',
                                ref.effectiveWhatsAppRecipient.isNotEmpty
                                    ? ref.effectiveWhatsAppRecipient
                                    : 'Not Available',
                              ),
                              if (ref.whatsappMessageId.trim().isNotEmpty)
                                buildDetailRow('Message ID', ref.whatsappMessageId.trim()),
                            ],
                          ),

                          if (!isOutgoing &&
                              isPending &&
                              (onAcceptReferral != null || onRejectReferral != null)) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                if (onRejectReferral != null)
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: isUpdating
                                          ? null
                                          : () async {
                                              setDetailsState(() => isUpdating = true);
                                              final ok = await onRejectReferral();
                                              if (!ctx.mounted) return;
                                              setDetailsState(() {
                                                isUpdating = false;
                                                if (ok) currentStatus = 'Rejected';
                                              });
                                            },
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: AppTheme.gsRed,
                                        side: const BorderSide(color: _kSoftRedBorder),
                                        padding: const EdgeInsets.symmetric(vertical: 11),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                      ),
                                      child: const Text('Decline', style: TextStyle(fontWeight: FontWeight.w700)),
                                    ),
                                  ),
                                if (onAcceptReferral != null && onRejectReferral != null)
                                  const SizedBox(width: 10),
                                if (onAcceptReferral != null)
                                  Expanded(
                                    child: ElevatedButton(
                                      onPressed: isUpdating
                                          ? null
                                          : () async {
                                              setDetailsState(() => isUpdating = true);
                                              final ok = await onAcceptReferral();
                                              if (!ctx.mounted) return;
                                              setDetailsState(() {
                                                isUpdating = false;
                                                if (ok) currentStatus = 'Accepted';
                                              });
                                            },
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.gsNavy,
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(vertical: 11),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                      ),
                                      child: const Text('Accept', style: TextStyle(fontWeight: FontWeight.w700)),
                                    ),
                                  ),
                              ],
                            ),
                          ],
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
    ),
  );
}

Future<void> showClinicNotificationsSheet({
  required BuildContext context,
  required List<AppNotificationModel> notifications,
  required ValueChanged<String> onMarkRead,
  Future<void> Function()? onMarkAllRead,
  ValueChanged<AppNotificationModel>? onTapNotification,
  Listenable? listenable,
  List<AppNotificationModel> Function()? notificationsBuilder,
}) {
  Widget buildBody(BuildContext ctx) {
    final currentList = notificationsBuilder != null
        ? notificationsBuilder()
        : notifications;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.72,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Clinic Notifications',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (onMarkAllRead != null && currentList.any((n) => !n.isRead))
                    TextButton(
                      key: const Key('clinic_mark_all_notifications_read'),
                      onPressed: () async {
                        await onMarkAllRead();
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: const Text(
                        'Mark all read',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (currentList.isEmpty)
                const _ClinicEmptyCard(
                  icon: Icons.notifications_none_rounded,
                  title: 'No new notifications',
                  subtitle: 'Clinic booking and referral updates appear here.',
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: currentList.length,
                    itemBuilder: (_, idx) {
                      final n = currentList[idx];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        leading: CircleAvatar(
                          backgroundColor: n.isRead ? _kSoftNavy : _kSoftRedBg,
                          child: Icon(
                            Icons.notifications_active_outlined,
                            size: 18,
                            color: n.isRead ? AppTheme.gsNavy : AppTheme.gsRed,
                          ),
                        ),
                        title: Text(
                          n.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                        subtitle: Text(
                          n.message,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        onTap: () {
                          if (!n.isRead) {
                            onMarkRead(n.id);
                          }
                          if (onTapNotification != null) {
                            Navigator.pop(ctx);
                            onTapNotification(n);
                          }
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => listenable != null
        ? ListenableBuilder(
            listenable: listenable,
            builder: (innerCtx, _) => buildBody(innerCtx),
          )
        : buildBody(ctx),
  );
}

Future<void> showClinicProfileSheet({
  required BuildContext context,
  required String clinicName,
  required String location,
  required String phone,
  required String email,
  required int doctorCount,
  required int bookingsCount,
  required VoidCallback onEditDetails,
  required VoidCallback onOpenDepartments,
  required VoidCallback onOpenProcedureRates,
  required VoidCallback onOpenFeaturedPlan,
  required Future<void> Function() onSignOut,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: responsiveSheetMaxHeight(ctx, factor: 0.85)),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 16, 20, responsiveSheetBottomPadding(ctx, extra: 20)),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: _kSoftNavy,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: _kSoftBorder),
                  ),
                  child: const Icon(
                    Icons.apartment_rounded,
                    color: AppTheme.gsNavy,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        clinicName.trim().isNotEmpty
                            ? clinicName.trim()
                            : 'Clinic Workspace',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: _kSoftRedBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Clinic Partner',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.gsRed,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (location.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                location.trim(),
                style: const TextStyle(fontSize: 12.5, color: AppTheme.textMedium),
              ),
            ],
            if (phone.trim().isNotEmpty || email.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                [if (phone.trim().isNotEmpty) phone.trim(), if (email.trim().isNotEmpty) email.trim()].join(' · '),
                style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              '$doctorCount attached doctor(s) · $bookingsCount clinic booking(s)',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.gsNavy,
              ),
            ),
            const Divider(height: 22),
            _ProfileMenuTile(
              icon: Icons.edit_outlined,
              label: 'Edit Clinic Details',
              onTap: () {
                Navigator.pop(ctx);
                onEditDetails();
              },
            ),
            _ProfileMenuTile(
              icon: Icons.apartment_rounded,
              label: 'Departments & Specialties',
              onTap: () {
                Navigator.pop(ctx);
                onOpenDepartments();
              },
            ),
            _ProfileMenuTile(
              icon: Icons.star_outline_rounded,
              label: 'Featured Plan',
              onTap: () {
                Navigator.pop(ctx);
                onOpenFeaturedPlan();
              },
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('clinic_sign_out_button'),
                onPressed: () async {
                  Navigator.pop(ctx);
                  await onSignOut();
                },
                icon: const Icon(Icons.logout_rounded, color: AppTheme.gsRed),
                label: const Text(
                  'Sign out',
                  style: TextStyle(
                    color: AppTheme.gsRed,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: _kSoftRedBorder),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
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

class _ProfileMenuTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ProfileMenuTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: AppTheme.gsNavy, size: 20),
      title: Text(
        label,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppTheme.gsNavy,
        ),
      ),
      trailing: const Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted),
      onTap: onTap,
    );
  }
}
