import 'package:flutter/material.dart';

import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../admin/presentation/widgets/gs_health_admin_overview.dart';

/// Filter keys for Coordinator request status buckets.
enum CoordinatorRequestFilter {
  all,
  submitted,
  newRequests,
  waitingForDoctor,
  contactingPatient,
  doctorIdentified,
  assigned,
  resolved,
  closed,
}

/// Helper to classify consultation requests consistently across Overview and Requests views.
class CoordinatorRequestClassifier {
  static bool isResolved(PatientConsultationRequest r) {
    final st = r.status.trim().toLowerCase().replaceAll('_', ' ');
    return st == 'completed' || st == 'resolved' || st == 'closed';
  }

  static bool isCancelled(PatientConsultationRequest r) {
    final st = r.status.trim().toLowerCase().replaceAll('_', ' ');
    return st == 'cancelled' || st == 'canceled' || st == 'rejected';
  }

  static bool hasAssignedDoctor(PatientConsultationRequest r) {
    final hasName = r.assignedDoctorName != null &&
        r.assignedDoctorName!.trim().isNotEmpty &&
        r.assignedDoctorName!.trim().toLowerCase() != 'null';
    final hasId =
        r.assignedDoctorId != null && r.assignedDoctorId!.trim().isNotEmpty;
    return hasName || hasId;
  }

  static bool isNewRequest(PatientConsultationRequest r) {
    if (hasAssignedDoctor(r) || isResolved(r) || isCancelled(r)) return false;
    final st = r.status.trim().toLowerCase().replaceAll('_', ' ');
    return st == 'pending admin review' ||
        st == 'submitted' ||
        st == 'pending' ||
        st == 'new';
  }

  static bool isWaiting(PatientConsultationRequest r) {
    return isWaitingForDoctor(r);
  }

  static bool isAssignedActive(PatientConsultationRequest r) {
    return hasAssignedDoctor(r) && !isResolved(r) && !isCancelled(r);
  }

  static List<PatientConsultationRequest> filter(
    List<PatientConsultationRequest> all,
    CoordinatorRequestFilter bucket,
  ) {
    String norm(String s) => s.trim().toLowerCase().replaceAll('_', ' ');
    switch (bucket) {
      case CoordinatorRequestFilter.all:
        return all;
      case CoordinatorRequestFilter.submitted:
        return all.where((r) => norm(r.status) == 'submitted').toList();
      case CoordinatorRequestFilter.newRequests:
        return all.where(isNewRequest).toList();
      case CoordinatorRequestFilter.waitingForDoctor:
        return waitingConsultationRequests(all);
      case CoordinatorRequestFilter.contactingPatient:
        return all
            .where((r) => norm(r.status) == 'contacting patient')
            .toList();
      case CoordinatorRequestFilter.doctorIdentified:
        return all
            .where((r) =>
                norm(r.status) == 'doctor identified' ||
                norm(r.status) == 'dentist suggested')
            .toList();
      case CoordinatorRequestFilter.assigned:
        return all.where(isAssignedActive).toList();
      case CoordinatorRequestFilter.resolved:
        return all
            .where((r) =>
                norm(r.status) == 'resolved' || norm(r.status) == 'completed')
            .toList();
      case CoordinatorRequestFilter.closed:
        return all.where((r) => norm(r.status) == 'closed').toList();
    }
  }
}

/// Clean, responsive KPI descriptor for the Coordinator Dashboard.
class CoordinatorStatCardItem {
  final String id;
  final String label;
  final int? value;
  final String statusHint;
  final IconData icon;
  final Color accentColor;
  final bool restricted;
  final VoidCallback? onTap;

  const CoordinatorStatCardItem({
    required this.id,
    required this.label,
    required this.value,
    required this.statusHint,
    required this.icon,
    required this.accentColor,
    this.restricted = false,
    this.onTap,
  });
}

/// GS HEALTH — Dedicated Admin Web Coordinator Overview Panel
///
/// Strictly isolated to Admin Web (`main_admin_web.dart` -> `/sub-admin`).
/// Renders a balanced healthcare operations overview with:
/// 1. Dashboard Overview (6-card adaptive KPI grid + Requests Overview buckets)
/// 2. Pending Patient Requests
/// 3. Doctor Availability
/// 4. Recent Assignments
/// 5. Recent Notifications
class AdminWebCoordinatorOverviewPanel extends StatelessWidget {
  static const Color _borderColor = Color(0xFFE2E8F0);
  static const Color _surfaceMuted = Color(0xFFF8FAFC);

  final bool isLoading;
  final String? errorMessage;
  final VoidCallback onRetry;

  final List<CoordinatorStatCardItem> stats;
  final List<PatientConsultationRequest> allRequests;
  final List<PatientConsultationRequest> waitingRequests;
  final List<DoctorModel> doctors;
  final List<PatientProfile> patients;
  final List<AppNotificationModel> notifications;
  final String districtSummary;
  final bool hasAssignedDistrict;

  final bool canViewRequests;
  final bool canAssignDoctor;
  final bool canViewPatients;
  final bool canViewDoctors;

  final void Function(CoordinatorRequestFilter filter) onOpenRequestsWithFilter;
  final void Function(PatientConsultationRequest req) onAssignRequest;
  final void Function(PatientConsultationRequest req) onUpdateStage;
  final VoidCallback onOpenDoctors;
  final VoidCallback onOpenNotifications;
  final VoidCallback onMarkAllNotificationsRead;
  final ValueChanged<String>? onMarkNotificationRead;

  const AdminWebCoordinatorOverviewPanel({
    super.key,
    required this.isLoading,
    required this.errorMessage,
    required this.onRetry,
    required this.stats,
    required this.allRequests,
    required this.waitingRequests,
    required this.doctors,
    required this.patients,
    required this.notifications,
    required this.districtSummary,
    required this.hasAssignedDistrict,
    required this.canViewRequests,
    required this.canAssignDoctor,
    required this.canViewPatients,
    required this.canViewDoctors,
    required this.onOpenRequestsWithFilter,
    required this.onAssignRequest,
    required this.onUpdateStage,
    required this.onOpenDoctors,
    required this.onOpenNotifications,
    required this.onMarkAllNotificationsRead,
    this.onMarkNotificationRead,
  });

  @override
  Widget build(BuildContext context) {
    final newRequests = allRequests
        .where(CoordinatorRequestClassifier.isNewRequest)
        .toList();
    final assignedRequests = allRequests
        .where(CoordinatorRequestClassifier.isAssignedActive)
        .toList();
    final resolvedRequests = allRequests
        .where(CoordinatorRequestClassifier.isResolved)
        .toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isCompact = width < 920;
        final horizontalPad = width >= 1200 ? 24.0 : 16.0;

        return SingleChildScrollView(
          key: const Key('coordinator_web_overview_scroll'),
          padding: EdgeInsets.fromLTRB(horizontalPad, 20, horizontalPad, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isLoading)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: LinearProgressIndicator(
                    minHeight: 2.5,
                    color: AppTheme.gsNavy,
                    backgroundColor: Color(0xFFE2E8F0),
                  ),
                ),

              if (errorMessage != null && errorMessage!.trim().isNotEmpty) ...[
                _buildErrorBanner(),
                const SizedBox(height: 16),
              ],

              if (!hasAssignedDistrict) ...[
                _buildNoDistrictWarningBanner(),
                const SizedBox(height: 16),
              ],

              // SECTION 1: Dashboard Overview — Statistics Cards
              _buildSectionHeading(
                title: 'Dashboard Overview',
                subtitle: hasAssignedDistrict
                    ? 'Live operational metrics scoped to $districtSummary.'
                    : 'Operational metrics for your Coordinator account.',
              ),
              const SizedBox(height: 12),
              _buildStatsGrid(width),

              const SizedBox(height: 22),

              // Requests Overview — 4 Status Buckets
              _buildRequestsOverviewCard(
                width: width,
                newCount: newRequests.length,
                waitingCount: waitingRequests.length,
                assignedCount: assignedRequests.length,
                resolvedCount: resolvedRequests.length,
              ),

              const SizedBox(height: 22),

              // SECTIONS 2 & 3: Pending Patient Requests + Doctor Availability
              if (!isCompact)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: _buildPendingRequestsSection(),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      flex: 2,
                      child: _buildDoctorAvailabilitySection(),
                    ),
                  ],
                )
              else ...[
                _buildPendingRequestsSection(),
                const SizedBox(height: 18),
                _buildDoctorAvailabilitySection(),
              ],

              const SizedBox(height: 20),

              // SECTIONS 4 & 5: Recent Assignments + Recent Notifications
              if (!isCompact)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: _buildRecentAssignmentsSection(assignedRequests),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      flex: 2,
                      child: _buildRecentNotificationsSection(),
                    ),
                  ],
                )
              else ...[
                _buildRecentAssignmentsSection(assignedRequests),
                const SizedBox(height: 18),
                _buildRecentNotificationsSection(),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: Color(0xFFDC2626), size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              errorMessage ?? 'Unable to refresh dashboard data.',
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFF991B1B),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Retry'),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF991B1B),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoDistrictWarningBanner() {
    return Container(
      key: const Key('coordinator_web_no_district_notice'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: const Row(
        children: [
          Icon(Icons.location_off_outlined,
              color: Color(0xFFB45309), size: 20),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'No district is currently assigned to your Coordinator account. Patient and request access remains restricted until Main Admin assigns a district.',
              style: TextStyle(
                fontSize: 12.5,
                color: Color(0xFF92400E),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeading({
    required String title,
    String? subtitle,
    Widget? trailing,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                  letterSpacing: -0.2,
                ),
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 12),
          trailing,
        ],
      ],
    );
  }

  Widget _buildStatsGrid(double availableWidth) {
    // 10 district metrics:
    // - Desktop (>= 1160px content): 5 columns (2 balanced rows of 5)
    // - Laptop (760–1159px): 3 columns
    // - Tablet (< 760px): 2 columns
    final int cols;
    if (availableWidth >= 1160) {
      cols = 5;
    } else if (availableWidth >= 760) {
      cols = 3;
    } else {
      cols = 2;
    }

    const double spacing = 12.0;
    final double cardWidth =
        ((availableWidth - (spacing * (cols - 1))) / cols).clamp(136.0, 420.0);

    return Wrap(
      key: const Key('coordinator_web_kpi_grid'),
      spacing: spacing,
      runSpacing: spacing,
      children: stats.map((item) {
        return SizedBox(
          width: cardWidth,
          height: 114,
          child: _CoordinatorKpiCard(item: item),
        );
      }).toList(),
    );
  }

  Widget _buildRequestsOverviewCard({
    required double width,
    required int newCount,
    required int waitingCount,
    required int assignedCount,
    required int resolvedCount,
  }) {
    final buckets = [
      _RequestBucketData(
        id: 'new',
        label: 'New Requests',
        count: canViewRequests ? newCount : null,
        hint: 'Recently submitted',
        color: const Color(0xFFB45309),
        bgColor: const Color(0xFFFEF3C7),
        icon: Icons.fiber_new_rounded,
        filter: CoordinatorRequestFilter.newRequests,
      ),
      _RequestBucketData(
        id: 'waiting',
        label: 'Waiting for Doctor',
        count: canViewRequests ? waitingCount : null,
        hint: 'Needs specialist match',
        color: const Color(0xFFDC2626),
        bgColor: const Color(0xFFFEE2E2),
        icon: Icons.hourglass_top_rounded,
        filter: CoordinatorRequestFilter.waitingForDoctor,
      ),
      _RequestBucketData(
        id: 'assigned',
        label: 'Assigned Requests',
        count: canViewRequests ? assignedCount : null,
        hint: 'Doctor assigned',
        color: const Color(0xFF1D4ED8),
        bgColor: const Color(0xFFDBEAFE),
        icon: Icons.assignment_turned_in_rounded,
        filter: CoordinatorRequestFilter.assigned,
      ),
      _RequestBucketData(
        id: 'resolved',
        label: 'Resolved Requests',
        count: canViewRequests ? resolvedCount : null,
        hint: 'Completed cases',
        color: const Color(0xFF047857),
        bgColor: const Color(0xFFD1FAE5),
        icon: Icons.check_circle_outline_rounded,
        filter: CoordinatorRequestFilter.resolved,
      ),
    ];

    final int cols = width >= 920 ? 4 : 2;
    const double spacing = 12.0;

    return _SectionCard(
      key: const Key('coordinator_web_requests_overview'),
      title: 'Requests Overview',
      subtitle: 'Track consultation requests across assignment stages in your district.',
      trailing: canViewRequests
          ? TextButton.icon(
              onPressed: () =>
                  onOpenRequestsWithFilter(CoordinatorRequestFilter.all),
              icon: const Icon(Icons.arrow_forward_rounded, size: 15),
              label: const Text('Manage All'),
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.gsNavy,
                textStyle: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            )
          : null,
      child: LayoutBuilder(
        builder: (context, inner) {
          final itemW =
              ((inner.maxWidth - (spacing * (cols - 1))) / cols).clamp(130.0, 420.0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: buckets.map((b) {
                  return SizedBox(
                    width: itemW,
                    child: InkWell(
                      key: Key('coordinator_bucket_${b.id}'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: canViewRequests
                          ? () => onOpenRequestsWithFilter(b.filter)
                          : null,
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _surfaceMuted,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _borderColor),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: b.bgColor,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(b.icon, color: b.color, size: 19),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    b.count == null ? '—' : '${b.count}',
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.gsNavy,
                                      height: 1.1,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    b.label,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF334155),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    b.hint,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: Color(0xFF64748B),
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
                  );
                }).toList(),
              ),
              if (canViewRequests && waitingCount == 0) ...[
                const SizedBox(height: 12),
                Container(
                  key: const Key('coordinator_waiting_compact_empty'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFBBF7D0)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded,
                          color: Color(0xFF15803D), size: 16),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'All caught up — no requests currently waiting for a doctor.',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF166534),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildPendingRequestsSection() {
    final preview = waitingRequests.take(5).toList();
    return _SectionCard(
      key: const Key('coordinator_web_pending_requests'),
      title: 'Pending Patient Requests',
      subtitle: canViewRequests
          ? '${waitingRequests.length} request${waitingRequests.length == 1 ? '' : 's'} waiting for specialist assignment'
          : 'Restricted by role permissions',
      trailing: canViewRequests
          ? TextButton(
              onPressed: () => onOpenRequestsWithFilter(
                  CoordinatorRequestFilter.waitingForDoctor),
              child: const Text(
                'View All',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy),
              ),
            )
          : null,
      child: !canViewRequests
          ? const _CompactEmptyState(
              icon: Icons.lock_outline_rounded,
              title: 'Access restricted',
              subtitle: 'Your Coordinator role does not include viewing requests.',
            )
          : preview.isEmpty
              ? const _CompactEmptyState(
                  icon: Icons.inbox_outlined,
                  title: 'No pending patient requests',
                  subtitle:
                      'New requests from your assigned district will appear here for doctor assignment.',
                )
              : Column(
                  children: [
                    for (int i = 0; i < preview.length; i++) ...[
                      _buildPendingRequestRow(preview[i]),
                      if (i < preview.length - 1)
                        const Divider(height: 1, color: _borderColor),
                    ],
                  ],
                ),
    );
  }

  Widget _buildPendingRequestRow(PatientConsultationRequest req) {
    final pName = canViewPatients
        ? (req.patientName.trim().isNotEmpty ? req.patientName.trim() : 'Patient')
        : 'Authorized Patient';
    final city = req.getDisplayCity(patients);
    final district = req.district.trim().isNotEmpty ? req.district.trim() : city;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.08),
            child: Text(
              pName.isNotEmpty ? pName[0].toUpperCase() : 'P',
              style: const TextStyle(
                color: AppTheme.gsNavy,
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        pName,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textDark,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusBadge.fromRequestStatus(req.status),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  req.problemDescription.trim().isNotEmpty
                      ? req.problemDescription.trim()
                      : req.problemCategory,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF475569),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 10,
                  runSpacing: 2,
                  children: [
                    if (district.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.location_on_outlined,
                              size: 13, color: Color(0xFF64748B)),
                          const SizedBox(width: 3),
                          Text(
                            district,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    if (canViewPatients && req.patientPhone.trim().isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.phone_outlined,
                              size: 13, color: Color(0xFF64748B)),
                          const SizedBox(width: 3),
                          SingleLinePhoneText(
                            req.patientPhone,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (canAssignDoctor)
            ElevatedButton(
              onPressed: () => onAssignRequest(req),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                elevation: 0,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: const Size(0, 34),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: const Text(
                'Assign',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDoctorAvailabilitySection() {
    final verifiedDoctors = doctors.where((d) => !d.isAccountDeleted).toList();
    final availableCount = verifiedDoctors.where((d) => d.isAvailable).length;
    final preview = verifiedDoctors.take(5).toList();

    return _SectionCard(
      key: const Key('coordinator_web_doctor_availability'),
      title: 'Doctor Availability',
      subtitle: canViewDoctors
          ? '$availableCount of ${verifiedDoctors.length} available in directory'
          : 'Restricted by role permissions',
      trailing: canViewDoctors
          ? TextButton(
              onPressed: onOpenDoctors,
              child: const Text(
                'Directory',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy),
              ),
            )
          : null,
      child: !canViewDoctors
          ? const _CompactEmptyState(
              icon: Icons.lock_outline_rounded,
              title: 'Access restricted',
              subtitle: 'Your Coordinator role does not include viewing doctors.',
            )
          : preview.isEmpty
              ? const _CompactEmptyState(
                  icon: Icons.medical_services_outlined,
                  title: 'No doctors available',
                  subtitle:
                      'Verified doctors in your directory will appear here with live availability.',
                )
              : Column(
                  children: [
                    for (int i = 0; i < preview.length; i++) ...[
                      _buildDoctorRow(preview[i]),
                      if (i < preview.length - 1)
                        const Divider(height: 1, color: _borderColor),
                    ],
                  ],
                ),
    );
  }

  Widget _buildDoctorRow(DoctorModel doc) {
    final available = doc.isAvailable;
    final statusText = available
        ? 'Available'
        : (doc.status.trim().isNotEmpty ? doc.status.trim() : 'Offline');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppTheme.gsNavy.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.medical_services_rounded,
                color: AppTheme.gsNavy, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  doc.name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textDark,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${doc.specialty}${doc.clinicName.isNotEmpty ? ' · ${doc.clinicName}' : ''}',
                  style: const TextStyle(
                    fontSize: 11.5,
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
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: available
                  ? const Color(0xFFD1FAE5)
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: available
                        ? const Color(0xFF047857)
                        : const Color(0xFF64748B),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  statusText,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: available
                        ? const Color(0xFF047857)
                        : const Color(0xFF475569),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentAssignmentsSection(
    List<PatientConsultationRequest> assignedRequests,
  ) {
    final preview = assignedRequests.take(5).toList();
    return _SectionCard(
      key: const Key('coordinator_web_recent_assignments'),
      title: 'Recent Assignments',
      subtitle: canViewRequests
          ? '${assignedRequests.length} active doctor assignment${assignedRequests.length == 1 ? '' : 's'}'
          : 'Restricted by role permissions',
      trailing: canViewRequests
          ? TextButton(
              onPressed: () =>
                  onOpenRequestsWithFilter(CoordinatorRequestFilter.assigned),
              child: const Text(
                'View All',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy),
              ),
            )
          : null,
      child: !canViewRequests
          ? const _CompactEmptyState(
              icon: Icons.lock_outline_rounded,
              title: 'Access restricted',
              subtitle:
                  'Your Coordinator role does not include viewing assignments.',
            )
          : preview.isEmpty
              ? const _CompactEmptyState(
                  icon: Icons.assignment_turned_in_outlined,
                  title: 'No recent doctor assignments',
                  subtitle:
                      'Assigned patient-doctor matches will be tracked here.',
                )
              : Column(
                  children: [
                    for (int i = 0; i < preview.length; i++) ...[
                      _buildAssignmentRow(preview[i]),
                      if (i < preview.length - 1)
                        const Divider(height: 1, color: _borderColor),
                    ],
                  ],
                ),
    );
  }

  Widget _buildAssignmentRow(PatientConsultationRequest req) {
    final pName = canViewPatients
        ? (req.patientName.trim().isNotEmpty ? req.patientName.trim() : 'Patient')
        : 'Authorized Patient';
    final docName = req.assignedDoctorName?.trim().isNotEmpty == true
        ? req.assignedDoctorName!.trim()
        : 'Assigned Specialist';
    final clinic = req.assignedDoctorClinic?.trim() ?? '';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.assignment_ind_rounded,
                color: Color(0xFF1D4ED8), size: 17),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$pName → $docName',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textDark,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (req.problemCategory.trim().isNotEmpty)
                      req.problemCategory.trim(),
                    if (clinic.isNotEmpty) clinic,
                  ].join(' · '),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _StatusBadge.fromRequestStatus(req.status),
          if (canAssignDoctor) ...[
            const SizedBox(width: 6),
            IconButton(
              icon: const Icon(Icons.track_changes_rounded,
                  size: 18, color: AppTheme.gsNavy),
              tooltip: 'Update Stage',
              onPressed: () => onUpdateStage(req),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRecentNotificationsSection() {
    final unreadCount = notifications.where((n) => !n.isRead).length;
    final preview = notifications.take(5).toList();

    return _SectionCard(
      key: const Key('coordinator_web_recent_notifications'),
      title: 'Recent Notifications',
      subtitle: unreadCount > 0
          ? '$unreadCount unread notification${unreadCount == 1 ? '' : 's'}'
          : 'All notifications read',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unreadCount > 0)
            TextButton(
              onPressed: onMarkAllNotificationsRead,
              child: const Text(
                'Mark read',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy),
              ),
            ),
          TextButton(
            onPressed: onOpenNotifications,
            child: const Text(
              'All',
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.gsNavy),
            ),
          ),
        ],
      ),
      child: preview.isEmpty
          ? const _CompactEmptyState(
              icon: Icons.notifications_none_rounded,
              title: 'No notifications yet',
              subtitle: 'Alerts and request updates will appear here.',
            )
          : Column(
              children: [
                for (int i = 0; i < preview.length; i++) ...[
                  _buildNotificationRow(preview[i]),
                  if (i < preview.length - 1)
                    const Divider(height: 1, color: _borderColor),
                ],
              ],
            ),
    );
  }

  Widget _buildNotificationRow(AppNotificationModel n) {
    return InkWell(
      key: Key('coordinator_overview_notification_item_${n.id}'),
      onTap: onMarkNotificationRead == null
          ? null
          : () {
              if (!n.isRead) {
                onMarkNotificationRead!(n.id);
              }
            },
      child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 3),
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: n.isRead ? const Color(0xFFCBD5E1) : AppTheme.gsRed,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  n.title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: n.isRead ? FontWeight.w600 : FontWeight.w800,
                    color: AppTheme.textDark,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  n.message,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF64748B),
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _CoordinatorKpiCard extends StatelessWidget {
  final CoordinatorStatCardItem item;

  const _CoordinatorKpiCard({required this.item});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: Key('coordinator_stat_${item.id}'),
        onTap: item.onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.025),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.label,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: item.accentColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      item.restricted ? Icons.lock_outline_rounded : item.icon,
                      color: item.restricted
                          ? const Color(0xFF94A3B8)
                          : item.accentColor,
                      size: 17,
                    ),
                  ),
                ],
              ),
              Text(
                item.restricted
                    ? '—'
                    : (item.value != null ? '${item.value}' : '0'),
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: item.restricted
                      ? const Color(0xFF94A3B8)
                      : AppTheme.gsNavy,
                  letterSpacing: -0.5,
                  height: 1.05,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: item.restricted
                          ? const Color(0xFFCBD5E1)
                          : item.accentColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      item.restricted ? 'Restricted' : item.statusHint,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
}

class _SectionCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  const _SectionCard({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.025),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF64748B),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _CompactEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _CompactEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: const Color(0xFF64748B), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;

  const _StatusBadge({
    required this.label,
    required this.fg,
    required this.bg,
  });

  factory _StatusBadge.fromRequestStatus(String raw) {
    final s = raw.trim().toLowerCase().replaceAll('_', ' ');
    if (s == 'completed' || s == 'resolved' || s == 'closed') {
      return const _StatusBadge(
        label: 'Completed',
        fg: Color(0xFF047857),
        bg: Color(0xFFD1FAE5),
      );
    }
    if (s == 'confirmed' || s == 'dentist accepted' || s == 'in progress') {
      return const _StatusBadge(
        label: 'In Progress',
        fg: Color(0xFF0369A1),
        bg: Color(0xFFE0F2FE),
      );
    }
    if (s == 'assigned' || s == 'dentist suggested' || s == 'appointment requested') {
      return const _StatusBadge(
        label: 'Assigned',
        fg: Color(0xFF1D4ED8),
        bg: Color(0xFFDBEAFE),
      );
    }
    if (s == 'cancelled' || s == 'canceled' || s == 'rejected') {
      return const _StatusBadge(
        label: 'Cancelled',
        fg: Color(0xFFB91C1C),
        bg: Color(0xFFFEE2E2),
      );
    }
    return const _StatusBadge(
      label: 'Pending',
      fg: Color(0xFFB45309),
      bg: Color(0xFFFEF3C7),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _RequestBucketData {
  final String id;
  final String label;
  final int? count;
  final String hint;
  final Color color;
  final Color bgColor;
  final IconData icon;
  final CoordinatorRequestFilter filter;

  const _RequestBucketData({
    required this.id,
    required this.label,
    required this.count,
    required this.hint,
    required this.color,
    required this.bgColor,
    required this.icon,
    required this.filter,
  });
}
