import 'package:flutter/material.dart';
import '../../../../core/models/referral_model.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/dental_ads_banner.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../admin/presentation/widgets/gs_health_admin_overview.dart';

/// GS HEALTH — Enterprise Desktop & Tablet Overview Panel (Admin Web Portal ONLY)
///
/// Replaces stretched 2-column mobile stat pills exclusively inside the Admin Web
/// Portal (`AdminWebPortalScope`) with:
/// - Compact 3/4-column KPI cards with balanced typography, max card width & uniform height.
/// - Compact quick-action bar (including Activity Calendar & Data Export shortcuts).
/// - Enterprise horizontal-scroll-safe Latest Appointments table.
/// - Two-column Recent Activity workspace preserving every existing Admin overview link.
class AdminWebOverviewPanel extends StatelessWidget {
  final List<AdminStatCardData> stats;
  final bool isLoading;
  final String? errorMessage;
  final VoidCallback? onRetry;
  final Future<void> Function()? onRefresh;

  final int waitingCount;
  final VoidCallback? onAssign;
  final VoidCallback? onOpenActivityCalendar;
  final VoidCallback? onOpenDataExport;

  final AdminQuickActionData clinicsAction;
  final AdminQuickActionData referralsAction;
  final AdminQuickActionData sponsoredAction;
  final AdminQuickActionData smsAction;

  final List<DentalAd> ads;
  final List<AdminAppointmentItem> appointments;
  final void Function(AdminAppointmentItem item)? onAppointmentTap;
  final VoidCallback? onViewAllAppointments;
  final List<PatientConsultationRequest> recentRequests;
  final VoidCallback? onViewAllRequests;
  final List<PatientReferral> recentReferrals;
  final VoidCallback? onViewAllReferrals;
  final List<DoctorModel> recentDoctors;
  final VoidCallback? onViewAllDoctors;
  final List<ClinicModel> recentClinics;
  final VoidCallback? onViewAllClinics;
  final List<PatientProfile> recentPatients;
  final VoidCallback? onViewAllPatients;

  const AdminWebOverviewPanel({
    super.key,
    required this.stats,
    required this.waitingCount,
    required this.clinicsAction,
    required this.referralsAction,
    required this.sponsoredAction,
    required this.smsAction,
    required this.ads,
    required this.appointments,
    this.isLoading = false,
    this.errorMessage,
    this.onRetry,
    this.onRefresh,
    this.onAssign,
    this.onOpenActivityCalendar,
    this.onOpenDataExport,
    this.onAppointmentTap,
    this.onViewAllAppointments,
    this.recentRequests = const [],
    this.onViewAllRequests,
    this.recentReferrals = const [],
    this.onViewAllReferrals,
    this.recentDoctors = const [],
    this.onViewAllDoctors,
    this.recentClinics = const [],
    this.onViewAllClinics,
    this.recentPatients = const [],
    this.onViewAllPatients,
  });

  @override
  Widget build(BuildContext context) {
    const primaryIds = {
      'patients',
      'dentists',
      'clinics',
      'appointments',
      'waiting',
      'pending_doctors',
      'total_referrals',
      'sub_admins',
    };
    final primaryStats = stats.where((s) => primaryIds.contains(s.id)).toList();
    final secondaryStats = stats.where((s) => !primaryIds.contains(s.id)).toList();

    return SingleChildScrollView(
      key: const Key('admin_web_overview_scroll'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Compact Executive Operations Header & Quick Actions
          _buildOperationsStrip(),
          const SizedBox(height: 18),

          if (errorMessage != null) ...[
            _buildErrorBanner(),
            const SizedBox(height: 16),
          ],

          // 2. Primary Enterprise KPI Grid (Compact 4-column desktop / 3-column tablet)
          _sectionTitle(
            'Key Platform Metrics',
            subtitle: 'Click any metric card to jump directly to its management view.',
          ),
          const SizedBox(height: 10),
          _buildCompactKpiGrid(
            primaryStats.isNotEmpty ? primaryStats : stats,
            gridKey: const Key('admin_web_kpi_grid_primary'),
          ),

          if (secondaryStats.isNotEmpty) ...[
            const SizedBox(height: 20),
            _sectionTitle(
              'Appointments, Referrals & Governance Breakdown',
              subtitle: 'Operational queue status across scheduling, referrals, and districts.',
            ),
            const SizedBox(height: 10),
            _buildCompactKpiGrid(
              secondaryStats,
              gridKey: const Key('admin_web_kpi_grid_secondary'),
            ),
          ],

          const SizedBox(height: 22),

          // 3. Enterprise Latest Appointments Table
          _buildAppointmentsTableCard(),

          const SizedBox(height: 20),

          // 4. Two-Column Recent Activity Grid
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCol = constraints.maxWidth >= 900;
              final cards = <Widget>[
                _buildRecentRequestsCard(),
                _buildRecentReferralsCard(),
                _buildRecentDoctorsCard(),
                _buildRecentClinicsCard(),
                _buildRecentPatientsCard(),
                _buildQuickToolsCard(),
              ];

              if (!twoCol) {
                return Column(
                  children: [
                    for (int i = 0; i < cards.length; i++) ...[
                      cards[i],
                      if (i < cards.length - 1) const SizedBox(height: 14),
                    ],
                  ],
                );
              }

              final rows = <Widget>[];
              for (int i = 0; i < cards.length; i += 2) {
                rows.add(
                  Padding(
                    padding: EdgeInsets.only(bottom: i + 2 < cards.length ? 16 : 0),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: cards[i]),
                          const SizedBox(width: 16),
                          Expanded(
                            child: i + 1 < cards.length ? cards[i + 1] : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }
              return Column(children: rows);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildOperationsStrip() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 760;
          final heading = Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.dashboard_customize_rounded, color: AppTheme.gsNavy, size: 20),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Clinical Operations Overview',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Real-time summary of patients, specialists, clinics, referrals, and appointments.',
                      style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (onAssign != null)
                ElevatedButton.icon(
                  key: const Key('admin_web_assign_btn'),
                  onPressed: onAssign,
                  icon: const Icon(Icons.assignment_ind_rounded, size: 15),
                  label: Text(
                    waitingCount > 0 ? 'Assign Requests ($waitingCount)' : 'Review Requests',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: waitingCount > 0 ? AppTheme.gsRed : AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                ),
              if (onOpenActivityCalendar != null)
                OutlinedButton.icon(
                  key: const Key('admin_web_open_cal_btn'),
                  onPressed: onOpenActivityCalendar,
                  icon: const Icon(Icons.event_available_rounded, size: 15, color: AppTheme.gsNavy),
                  label: const Text(
                    'Activity Calendar',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                ),
              if (onOpenDataExport != null)
                OutlinedButton.icon(
                  key: const Key('admin_web_open_export_btn'),
                  onPressed: onOpenDataExport,
                  icon: const Icon(Icons.download_for_offline_outlined, size: 15, color: AppTheme.gsNavy),
                  label: const Text(
                    'Data Export',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                ),
            ],
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading,
                const SizedBox(height: 12),
                actions,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: heading),
              const SizedBox(width: 14),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      key: const Key('admin_overview_error_banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              errorMessage ?? 'Unable to load latest overview metrics.',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF991B1B)),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              child: const Text('Retry', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title, {String? subtitle}) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
              ),
              if (subtitle != null)
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Compact, professionally proportioned 3/4-column enterprise KPI grid.
  /// Never stretches cards to oversized full-width pills.
  Widget _buildCompactKpiGrid(List<AdminStatCardData> items, {required Key gridKey}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final int cols = w >= 1040 ? 4 : (w >= 680 ? 3 : 2);
        const double spacing = 12;
        final double rawCardWidth = (w - spacing * (cols - 1)) / cols;
        final double cardWidth = rawCardWidth.clamp(160.0, 320.0);

        final bool anySubtitle = items.any(
          (i) => i.subtitle != null && i.subtitle!.trim().isNotEmpty && !i.restricted,
        );
        return Wrap(
          key: gridKey,
          spacing: spacing,
          runSpacing: spacing,
          children: items
              .map(
                (item) => SizedBox(
                  width: cardWidth,
                  height: anySubtitle ? 114 : 98,
                  child: _EnterpriseKpiCard(data: item, isLoading: isLoading),
                ),
              )
              .toList(),
        );
      },
    );
  }

  Widget _buildAppointmentsTableCard() {
    final visible = appointments.take(8).toList();
    return _panelContainer(
      title: 'Recent Appointments',
      countBadge: '${appointments.length}',
      actionLabel: 'View Schedule',
      onAction: onViewAllAppointments,
      child: visible.isEmpty
          ? _emptyNotice('No appointments recorded yet.')
          : LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: DataTable(
                      headingRowHeight: 38,
                      dataRowMinHeight: 44,
                      dataRowMaxHeight: 50,
                      horizontalMargin: 12,
                      columnSpacing: 20,
                      headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
                      columns: const [
                        DataColumn(label: Text('Patient', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.gsNavy))),
                        DataColumn(label: Text('Doctor', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.gsNavy))),
                        DataColumn(label: Text('Clinic', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.gsNavy))),
                        DataColumn(label: Text('Date & Slot', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.gsNavy))),
                        DataColumn(label: Text('Mode', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.gsNavy))),
                        DataColumn(label: Text('Status', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.gsNavy))),
                        DataColumn(label: Text('Action', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.gsNavy))),
                      ],
                      rows: visible.map((appt) {
                        final stColor = _statusColor(appt.status);
                        return DataRow(
                          cells: [
                            DataCell(
                              Text(
                                appt.patientName.isNotEmpty ? appt.patientName : 'Patient',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
                              ),
                            ),
                            DataCell(
                              Text(
                                appt.dentistName.isNotEmpty ? appt.dentistName : 'Unassigned',
                                style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark),
                              ),
                            ),
                            DataCell(
                              Text(
                                appt.clinicName.isNotEmpty ? appt.clinicName : '—',
                                style: const TextStyle(fontSize: 12, color: AppTheme.textMedium),
                              ),
                            ),
                            DataCell(
                              Text(
                                [appt.dateRaw, appt.timeSlot].where((s) => s.trim().isNotEmpty).join(' • '),
                                style: const TextStyle(fontSize: 12, color: AppTheme.textMedium),
                              ),
                            ),
                            DataCell(
                              Text(
                                appt.mode.isNotEmpty ? appt.mode : 'IN-CLINIC',
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.gsNavy),
                              ),
                            ),
                            DataCell(
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: stColor.withValues(alpha: 0.11),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  appt.status.isNotEmpty ? appt.status : 'Pending',
                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: stColor),
                                ),
                              ),
                            ),
                            DataCell(
                              TextButton(
                                onPressed: onAppointmentTap == null ? null : () => onAppointmentTap!(appt),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  minimumSize: Size.zero,
                                ),
                                child: const Text('Details', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildRecentRequestsCard() {
    final items = recentRequests.take(4).toList();
    return _panelContainer(
      title: 'Patient Problem Requests',
      countBadge: '${recentRequests.length}',
      actionLabel: 'View All',
      onAction: onViewAllRequests,
      child: items.isEmpty
          ? _emptyNotice('No patient symptom requests pending.')
          : Column(
              children: items
                  .map(
                    (r) => _compactListRow(
                      title: r.patientName.isNotEmpty ? r.patientName : 'Patient',
                      subtitle: [r.problemCategory, r.severity].where((s) => s.trim().isNotEmpty).join(' • '),
                      badge: r.status,
                      badgeColor: _statusColor(r.status),
                    ),
                  )
                  .toList(),
            ),
    );
  }

  Widget _buildRecentReferralsCard() {
    final items = recentReferrals.take(4).toList();
    return _panelContainer(
      title: 'Recent Referrals',
      countBadge: '${recentReferrals.length}',
      actionLabel: 'Manage',
      onAction: onViewAllReferrals,
      child: items.isEmpty
          ? _emptyNotice('No referrals recorded yet.')
          : Column(
              children: items
                  .map(
                    (r) => _compactListRow(
                      title: r.referredPatientName.trim().isNotEmpty ? r.referredPatientName.trim() : 'Referred Patient',
                      subtitle: 'To: ${r.doctorName.trim().isNotEmpty ? r.doctorName.trim() : (r.requiredSpecialist.trim().isNotEmpty ? r.requiredSpecialist.trim() : 'Specialist')}',
                      badge: r.status,
                      badgeColor: _statusColor(r.status),
                    ),
                  )
                  .toList(),
            ),
    );
  }

  Widget _buildRecentDoctorsCard() {
    final items = recentDoctors.take(4).toList();
    return _panelContainer(
      title: 'Doctors & Specialists',
      countBadge: '${recentDoctors.length}',
      actionLabel: 'Directory',
      onAction: onViewAllDoctors,
      child: items.isEmpty
          ? _emptyNotice('No doctors registered yet.')
          : Column(
              children: items
                  .map(
                    (d) => _compactListRow(
                      title: d.name,
                      subtitle: [d.specialty, d.clinicName].where((s) => s.trim().isNotEmpty).join(' • '),
                      badge: d.verificationStatus,
                      badgeColor: _statusColor(d.verificationStatus),
                    ),
                  )
                  .toList(),
            ),
    );
  }

  Widget _buildRecentClinicsCard() {
    final items = recentClinics.take(4).toList();
    return _panelContainer(
      title: 'Registered Clinics',
      countBadge: '${recentClinics.length}',
      actionLabel: 'Directory',
      onAction: onViewAllClinics,
      child: items.isEmpty
          ? _emptyNotice('No clinics registered yet.')
          : Column(
              children: items
                  .map(
                    (c) => _compactListRow(
                      title: c.clinicName,
                      subtitle: [c.city, c.state].where((s) => s.trim().isNotEmpty).join(', '),
                      badge: c.verificationStatus,
                      badgeColor: _statusColor(c.verificationStatus),
                    ),
                  )
                  .toList(),
            ),
    );
  }

  Widget _buildRecentPatientsCard() {
    final items = recentPatients.take(4).toList();
    return _panelContainer(
      title: 'Recent Patients',
      countBadge: '${recentPatients.length}',
      actionLabel: 'Directory',
      onAction: onViewAllPatients,
      child: items.isEmpty
          ? _emptyNotice('No patients registered yet.')
          : Column(
              children: items
                  .map(
                    (p) => _compactListRow(
                      title: p.name.isNotEmpty ? p.name : 'Patient',
                      phone: p.phone,
                      subtitle: [p.city, p.state].where((s) => s.trim().isNotEmpty).join(', '),
                      badge: 'Patient',
                      badgeColor: AppTheme.gsNavy,
                    ),
                  )
                  .toList(),
            ),
    );
  }

  Widget _buildQuickToolsCard() {
    final quickItems = [clinicsAction, referralsAction, sponsoredAction, smsAction];
    return _panelContainer(
      title: 'Admin Shortcuts & Tools',
      countBadge: '${quickItems.length}',
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: quickItems.map((action) {
          return OutlinedButton.icon(
            key: Key('admin_web_quick_${action.id}'),
            onPressed: action.restricted ? null : action.onTap,
            icon: Icon(action.icon, size: 16, color: AppTheme.gsNavy),
            label: Text(
              action.label,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
              backgroundColor: const Color(0xFFF8FAFC),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _panelContainer({
    required String title,
    String? countBadge,
    String? actionLabel,
    VoidCallback? onAction,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.025),
            blurRadius: 8,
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
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (countBadge != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          countBadge,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (actionLabel != null && onAction != null)
                TextButton(
                  onPressed: onAction,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                  ),
                  child: Text(
                    actionLabel,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.primaryBlue),
                  ),
                ),
            ],
          ),
          const Divider(height: 18, color: Color(0xFFF1F5F9)),
          child,
        ],
      ),
    );
  }

  Widget _compactListRow({
    required String title,
    String phone = '',
    required String subtitle,
    required String badge,
    required Color badgeColor,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFFFAFBFD),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: const Color(0xFFF1F5F9)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (phone.trim().isNotEmpty)
                    SingleLinePhoneText(
                      phone.trim(),
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.gsNavy),
                    )
                  else if (subtitle.trim().isNotEmpty)
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.11),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                badge.isNotEmpty ? badge : 'Active',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: badgeColor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyNotice(String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Text(message, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
    );
  }

  Color _statusColor(String status) {
    final s = status.trim().toLowerCase();
    if (s.contains('complet') || s.contains('approv') || s.contains('verif') || s.contains('accept') || s == 'active') {
      return const Color(0xFF059669);
    }
    if (s.contains('cancel') || s.contains('reject') || s.contains('declin')) {
      return AppTheme.gsRed;
    }
    if (s.contains('confirm') || s.contains('assign')) {
      return const Color(0xFF2563EB);
    }
    return const Color(0xFFD97706);
  }
}

class _EnterpriseKpiCard extends StatelessWidget {
  final AdminStatCardData data;
  final bool isLoading;

  const _EnterpriseKpiCard({
    required this.data,
    required this.isLoading,
  });

  @override
  Widget build(BuildContext context) {
    final accent = data.accentRed ? AppTheme.gsRed : AppTheme.gsNavy;
    final iconBg = data.accentRed ? const Color(0xFFFEF2F2) : const Color(0xFFEFF6FF);

    return Material(
      key: Key('admin_web_stat_${data.id}'),
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: data.restricted ? null : data.onTap,
        borderRadius: BorderRadius.circular(12),
        hoverColor: const Color(0xFFF8FAFC),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.025),
                blurRadius: 6,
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
                      data.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMedium,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: iconBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(data.icon, size: 16, color: accent),
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: isLoading && data.value == null
                        ? Container(
                            key: Key('admin_web_stat_loading_${data.id}'),
                            width: 44,
                            height: 24,
                            decoration: BoxDecoration(
                              color: const Color(0xFFE2E8F0),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          )
                        : Text(
                            (data.restricted || data.value == null) ? '—' : '${data.value}',
                            key: Key('admin_web_stat_value_${data.id}'),
                            style: TextStyle(
                              fontSize: 25,
                              height: 1.05,
                              fontWeight: FontWeight.w800,
                              color: data.accentRed && (data.value ?? 0) > 0
                                  ? AppTheme.gsRed
                                  : AppTheme.gsNavy,
                            ),
                          ),
                  ),
                  if (!data.restricted && data.onTap != null)
                    const Icon(Icons.arrow_forward_rounded, size: 15, color: Color(0xFF94A3B8)),
                ],
              ),
              if (data.subtitle != null && data.subtitle!.trim().isNotEmpty && !data.restricted) ...[
                const SizedBox(height: 2),
                Text(
                  data.subtitle!.trim(),
                  key: Key('admin_web_stat_subtitle_${data.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
