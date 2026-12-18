import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/permissions.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/cross_tab_session_sync.dart';
import '../../../../core/services/firebase_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/denta_guru_logo.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../admin/presentation/screens/patient_details_screen.dart';
import '../../../admin/presentation/widgets/admin_global_visits_calendar.dart';
import '../../../admin/presentation/widgets/gs_health_admin_overview.dart';
import '../../admin_web_portal_scope.dart';
import '../../admin_web_router.dart';
import '../../admin_web_session_guard.dart';
import '../widgets/admin_web_coordinator_overview_panel.dart';

/// Navigation tabs for the Admin Web Coordinator Dashboard.
enum _CoordinatorSection {
  overview,
  requests,
  doctors,
  clinics,
  patients,
  appointments,
  assignments,
  notifications,
  profile,
  reports,
}

/// GS HEALTH — Dedicated Admin Web Coordinator Dashboard Shell
///
/// Strictly isolated to Admin Web (`main_admin_web.dart` -> `/sub-admin`).
/// Does NOT modify any mobile app screens (Patient, Doctor, Clinic, or Mobile Sub-Admin).
/// Preserves all existing Coordinator permissions, district scoping, data syncing,
/// doctor assignment workflows, stage updates, and session management.
class AdminWebCoordinatorShellScreen extends StatefulWidget {
  final bool enableAutoSync;

  const AdminWebCoordinatorShellScreen({
    super.key,
    this.enableAutoSync = true,
  });

  @override
  State<AdminWebCoordinatorShellScreen> createState() =>
      _AdminWebCoordinatorShellScreenState();
}

class _AdminWebCoordinatorShellScreenState
    extends State<AdminWebCoordinatorShellScreen>
    with WidgetsBindingObserver {
  static const Color _canvasBg = Color(0xFFF4F7FB);
  static const Color _outerBackdrop = Color(0xFFE2E8F0);
  static const Color _borderColor = Color(0xFFE2E8F0);

  final PatientProblemService _service = PatientProblemService();

  _CoordinatorSection _activeSection = _CoordinatorSection.overview;
  CoordinatorRequestFilter _requestFilter = CoordinatorRequestFilter.all;

  bool _isLoading = false;
  String? _errorMessage;
  List<AdminAppointmentItem> _overviewAppointments = const [];

  Timer? _autoSyncTimer;
  Timer? _sessionMaintenanceTimer;
  RealtimeChannel? _realtimeChannel;
  bool _isBackgroundSyncing = false;
  bool _redirectingToLogin = false;
  bool _isAppActive = true;
  bool _realtimeConnected = false;
  bool _realtimeDisconnected = false;

  // Search & filter states
  String _requestSearch = '';
  String _doctorSearch = '';
  String _doctorFilter = 'all'; // 'all', 'available', 'pending'
  String _clinicSearch = '';
  String _patientSearch = '';
  String _patientStatusFilter = 'all'; // 'all', 'active', 'assigned', 'completed'

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.addListener(_onServiceUpdate);

    AdminWebSessionGuard()
        .sessionExpiredNotice
        .addListener(_handleSessionInvalidated);
    SessionService()
        .remoteRevocationMessage
        .addListener(_handleSessionInvalidated);
    SessionService()
        .crossTabSessionEvent
        .addListener(_handleCrossTabSessionChange);
    SessionService().ensureCrossTabSyncInitialized();

    if (widget.enableAutoSync) {
      _sessionMaintenanceTimer = Timer.periodic(
        const Duration(minutes: 10),
        (_) {
          if (!mounted || _redirectingToLogin) return;
          unawaited(AdminWebSessionGuard().handleResumeRefresh());
        },
      );

      // Fallback polling (90s, lightweight operational feeds only) — paused when tab is inactive or Realtime is connected
      _autoSyncTimer = Timer.periodic(const Duration(seconds: 90), (_) async {
        if (!mounted || !_isAppActive || _realtimeConnected || _isBackgroundSyncing) return;
        if (SessionService().currentSession == null) return;
        await _syncOperationalFeedsQuietly();
      });

      unawaited(_initRealtime());
      _refreshOverviewData();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        FirebaseService.consumePendingNotificationNavigation();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoSyncTimer?.cancel();
    _sessionMaintenanceTimer?.cancel();
    if (_realtimeChannel != null) {
      try {
        Supabase.instance.client.removeChannel(_realtimeChannel!);
      } catch (_) {}
    }
    AdminWebSessionGuard()
        .sessionExpiredNotice
        .removeListener(_handleSessionInvalidated);
    SessionService()
        .remoteRevocationMessage
        .removeListener(_handleSessionInvalidated);
    SessionService()
        .crossTabSessionEvent
        .removeListener(_handleCrossTabSessionChange);
    _service.removeListener(_onServiceUpdate);
    super.dispose();
  }

  void _onServiceUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _syncOperationalFeedsQuietly() async {
    if (!mounted || _isBackgroundSyncing) return;
    _isBackgroundSyncing = true;
    try {
      await Future.wait([
        _service.syncProblemRequestsFromApi(),
        _service.syncNotificationsFromApi(role: 'Admin'),
        _refreshOverviewAppointmentsQuietly(),
      ]);
    } finally {
      _isBackgroundSyncing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppActive = true;
      if (mounted && widget.enableAutoSync && SessionService().currentSession != null) {
        unawaited(_syncOperationalFeedsQuietly());
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isAppActive = false;
    }
  }

  Future<void> _initRealtime() async {
    if (_realtimeChannel != null) return;
    try {
      await SessionService().bindRealtimeSession();
    } catch (_) {}
    if (!mounted || _realtimeChannel != null) return;
    try {
      _realtimeChannel = Supabase.instance.client
          .channel(
              'admin_web_coord_realtime_${DateTime.now().millisecondsSinceEpoch}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'patient_problem_requests',
            callback: (_) {
              if (mounted) _service.syncProblemRequestsFromApi();
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            callback: (_) {
              if (mounted) _service.syncNotificationsFromApi(role: 'Admin');
            },
          )
          .subscribe((status, err) {
            if (status == RealtimeSubscribeStatus.subscribed) {
              final wasDisconnected = _realtimeDisconnected;
              _realtimeConnected = true;
              _realtimeDisconnected = false;
              if (wasDisconnected && mounted) {
                unawaited(_syncOperationalFeedsQuietly());
              }
            } else if (status == RealtimeSubscribeStatus.channelError ||
                status == RealtimeSubscribeStatus.timedOut ||
                status == RealtimeSubscribeStatus.closed) {
              _realtimeConnected = false;
              _realtimeDisconnected = true;
            }
          });
    } catch (_) {
      _realtimeConnected = false;
    }
  }

  void _handleCrossTabSessionChange() {
    if (!mounted || _redirectingToLogin) return;
    final event = SessionService().crossTabSessionEvent.value;
    if (event == null) return;
    final current = SessionService().currentSession;
    if (event.type == CrossTabSessionEventType.sessionCleared ||
        current == null ||
        current.token.trim().isEmpty) {
      _redirectingToLogin = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        GoRouter.maybeOf(context)?.go('/login?expired=1');
      });
      return;
    }
    if (!isAuthorizedAdminWebRole(current.role)) {
      _redirectingToLogin = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        GoRouter.maybeOf(context)?.go('/login?denied=role');
      });
    }
  }

  void _handleSessionInvalidated() {
    if (!mounted || _redirectingToLogin) return;
    final guardMsg = AdminWebSessionGuard().sessionExpiredNotice.value;
    final revMsg = SessionService().remoteRevocationMessage.value;
    if ((guardMsg == null || guardMsg.trim().isEmpty) &&
        (revMsg == null || revMsg.trim().isEmpty)) {
      return;
    }
    _redirectingToLogin = true;
    if (revMsg != null && revMsg.trim().isNotEmpty) {
      SessionService().acknowledgeRemoteRevocation();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      GoRouter.maybeOf(context)?.go('/login?expired=1');
    });
  }

  Future<void> _refreshOverviewAppointmentsQuietly() async {
    if (!_service.hasPermission(AppPermissions.appointmentView)) return;
    try {
      final items = await _loadScopedOverviewAppointments();
      if (!mounted) return;
      setState(() => _overviewAppointments = items);
    } catch (_) {}
  }

  Future<List<AdminAppointmentItem>> _loadScopedOverviewAppointments() async {
    final rows = await ApiService().fetchAllAppointmentsForAdmin();
    final allowedRows = rows.whereType<Map>().where((r) {
      final patObj = r['patient'] is Map
          ? r['patient'] as Map
          : (r['users'] is Map ? r['users'] as Map : const {});
      final pid =
          (r['patient_id'] ?? r['patientId'] ?? patObj['id'] ?? '').toString();
      final pPhone =
          (r['patient_phone'] ?? r['phone'] ?? patObj['phone'] ?? '')
              .toString();
      final pDistId = (r['patientDistrictId'] ??
              r['patient_district_id'] ??
              patObj['districtId'] ??
              patObj['district_id'] ??
              '')
          .toString();
      final pDist = (r['patientDistrict'] ??
              r['patient_district'] ??
              patObj['district'] ??
              '')
          .toString();
      final pCity =
          (r['patientCity'] ?? r['patient_city'] ?? patObj['city'] ?? '')
              .toString();
      final pState =
          (r['patientState'] ?? r['patient_state'] ?? patObj['state'] ?? '')
              .toString();
      final pPin = (r['patientPincode'] ??
              r['patient_pincode'] ??
              patObj['pincode'] ??
              '')
          .toString();
      return _service.isPatientRecordOrAppointmentAllowed(
        patientId: pid,
        patientPhone: pPhone,
        districtId: pDistId,
        district: pDist,
        city: pCity,
        state: pState,
        pincode: pPin,
      );
    }).toList();
    return deduplicateAdminAppointments(
      allowedRows
          .map(
            (r) => AdminAppointmentItem.fromRow(
              r,
              patients: _service.getPatientsForCurrentRole(),
              doctors: _service.allDoctors,
            ),
          )
          .toList(),
    );
  }

  Future<void> _refreshOverviewData() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }
    try {
      await SessionService().ensureAuthenticatedSession();
      await _service.ensureStorageLoaded();
      await _service.syncAllDataFromApi(forceRefresh: true);
      if (_service.hasPermission(AppPermissions.assignmentView) ||
          _service.hasPermission(AppPermissions.referralView)) {
        await _service.syncAssignmentHistoryFromApi();
      }
      List<AdminAppointmentItem> items = const [];
      if (_service.hasPermission(AppPermissions.appointmentView)) {
        items = await _loadScopedOverviewAppointments();
      }
      if (!mounted) return;
      setState(() {
        _overviewAppointments = items;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  // Permission helpers
  bool get _canAssignView =>
      _service.hasPermission(AppPermissions.assignmentView) ||
      _service.hasPermission(AppPermissions.referralView);
  bool get _canAssignCreate =>
      _service.hasPermission(AppPermissions.assignmentCreate);
  bool get _canProblemView =>
      _service.hasPermission(AppPermissions.problemView);
  bool get _canProblemUpdate =>
      _service.hasPermission(AppPermissions.problemUpdate);
  bool get _canViewRequests => _canAssignView || _canProblemView;
  bool get _canPatientView =>
      _service.hasPermission(AppPermissions.patientView);
  bool get _canDentistView =>
      _service.hasPermission(AppPermissions.dentistView) ||
      _service.hasPermission(AppPermissions.clinicView);
  bool get _canDentistManage =>
      _service.hasPermission(AppPermissions.dentistManage);
  bool get _canAppointmentView =>
      _service.hasPermission(AppPermissions.appointmentView);
  bool get _canReportView =>
      _service.hasPermission(AppPermissions.reportView);

  bool get _hasAnyOperationalModule =>
      _canViewRequests ||
      _canPatientView ||
      _canDentistView ||
      _canAppointmentView ||
      _canReportView;

  List<AppNotificationModel> get _coordinatorNotifications => _service
      .appNotifications
      .where((n) =>
          n.recipientRole == 'Sub-Admin' ||
          n.recipientRole == 'Admin' ||
          n.recipientId == 'ALL_ADMINS')
      .toList();

  String get _districtSummary {
    final districts = _service.subAdminDistricts;
    if (districts.isEmpty) return 'No District Assigned';
    return districts.map((d) {
      final name = (d['name'] ?? 'District').toString().trim();
      final state = (d['state'] ?? '').toString().trim();
      return state.isNotEmpty ? '$name ($state)' : name;
    }).join(', ');
  }

  void _showRestrictedMessage(String area) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
              'Access restricted: your Coordinator role cannot open $area.'),
          backgroundColor: AppTheme.gsRed,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _selectSection(_CoordinatorSection section, {bool closeDrawer = false}) {
    if (closeDrawer && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    if (section == _CoordinatorSection.requests && !_canViewRequests) {
      _showRestrictedMessage('requests & assignments');
      return;
    }
    if (section == _CoordinatorSection.doctors && !_canDentistView) {
      _showRestrictedMessage('doctors directory');
      return;
    }
    if (section == _CoordinatorSection.clinics &&
        !(_canDentistView || _canReportView)) {
      _showRestrictedMessage('clinics directory');
      return;
    }
    if (section == _CoordinatorSection.assignments && !_canAssignView) {
      _showRestrictedMessage('assignments');
      return;
    }
    if (section == _CoordinatorSection.patients && !_canPatientView) {
      _showRestrictedMessage('patients directory');
      return;
    }
    if (section == _CoordinatorSection.appointments && !_canAppointmentView) {
      _showRestrictedMessage('appointments');
      return;
    }
    if (section == _CoordinatorSection.reports && !_canReportView) {
      _showRestrictedMessage('reports');
      return;
    }
    setState(() => _activeSection = section);
  }

  String _sectionTitle(_CoordinatorSection section) {
    switch (section) {
      case _CoordinatorSection.overview:
        return 'Coordinator Dashboard';
      case _CoordinatorSection.requests:
        return 'Patient Requests';
      case _CoordinatorSection.doctors:
        return 'District Doctors';
      case _CoordinatorSection.clinics:
        return 'District Clinics';
      case _CoordinatorSection.patients:
        return 'District Patients';
      case _CoordinatorSection.notifications:
        return 'Notifications';
      case _CoordinatorSection.profile:
        return 'Coordinator Profile';
      case _CoordinatorSection.appointments:
        return 'Appointments & Referrals';
      case _CoordinatorSection.assignments:
        return 'Assignments';
      case _CoordinatorSection.reports:
        return 'Overview & Reports';
    }
  }

  @override
  Widget build(BuildContext context) {
    final notifications = _coordinatorNotifications;
    final unreadCount = notifications.where((n) => !n.isRead).length;
    final filteredRequests = _service.getRequestsForCurrentRole();
    final waiting = waitingConsultationRequests(filteredRequests);

    return AdminWebPortalScope(
      child: Container(
        key: const Key('coordinator_web_desktop_shell'),
        color: _outerBackdrop,
        child: LayoutBuilder(
          builder: (context, outerConstraints) {
            final isUltraWide = outerConstraints.maxWidth > 1600;
            return Center(
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: isUltraWide ? 1600 : double.infinity,
                ),
                decoration: isUltraWide
                    ? BoxDecoration(
                        color: _canvasBg,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 28,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      )
                    : const BoxDecoration(color: _canvasBg),
                clipBehavior: isUltraWide ? Clip.antiAlias : Clip.none,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isDesktop = constraints.maxWidth >= 1024;
                    return Scaffold(
                      backgroundColor: _canvasBg,
                      drawer: isDesktop
                          ? null
                          : Drawer(
                              width: 268,
                              backgroundColor: Colors.white,
                              child: _buildSidebar(
                                isDrawer: true,
                                waitingCount: waiting.length,
                                unreadCount: unreadCount,
                              ),
                            ),
                      body: Row(
                        children: [
                          if (isDesktop)
                            Container(
                              width: 252,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                border: Border(
                                  right: BorderSide(color: _borderColor),
                                ),
                              ),
                              child: _buildSidebar(
                                isDrawer: false,
                                waitingCount: waiting.length,
                                unreadCount: unreadCount,
                              ),
                            ),
                          Expanded(
                            child: Column(
                              children: [
                                _buildTopHeader(
                                  isDesktop: isDesktop,
                                  availableWidth: isDesktop
                                      ? constraints.maxWidth - 252
                                      : constraints.maxWidth,
                                  unreadCount: unreadCount,
                                  waitingCount: waiting.length,
                                ),
                                Expanded(
                                  child: !_hasAnyOperationalModule &&
                                          _activeSection !=
                                              _CoordinatorSection.profile &&
                                          _activeSection !=
                                              _CoordinatorSection.notifications
                                      ? _buildNoPermissionsRestrictedState()
                                      : _buildActiveSectionBody(
                                          filteredRequests: filteredRequests,
                                          waitingRequests: waiting,
                                          notifications: notifications,
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSidebar({
    required bool isDrawer,
    required int waitingCount,
    required int unreadCount,
  }) {
    final coordName = _service.subAdminName.trim().isNotEmpty
        ? _service.subAdminName.trim()
        : 'Coordinator';
    final coordEmail = _service.subAdminEmail.trim().isNotEmpty
        ? _service.subAdminEmail.trim()
        : 'District Coordinator';
    final districts = _service.subAdminDistricts;

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Brand Logo on the left
          Container(
            height: 68,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: _borderColor)),
            ),
            child: const Row(
              children: [
                GsHealthLogo(
                  height: 36,
                  alignment: Alignment.centerLeft,
                  responsive: false,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'GS HEALTH',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                          letterSpacing: 0.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'Coordinator Portal',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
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

          // Assigned District Card
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
            child: Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: districts.isNotEmpty
                    ? const Color(0xFFF0F4FA)
                    : const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: districts.isNotEmpty
                      ? const Color(0xFFD5E1F2)
                      : const Color(0xFFFECACA),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.location_on_rounded,
                        size: 14,
                        color: districts.isNotEmpty
                            ? AppTheme.gsNavy
                            : AppTheme.gsRed,
                      ),
                      const SizedBox(width: 5),
                      const Expanded(
                        child: Text(
                          'ASSIGNED DISTRICT',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF64748B),
                            letterSpacing: 0.5,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _districtSummary,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: districts.isNotEmpty
                          ? AppTheme.gsNavy
                          : const Color(0xFF991B1B),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),

          // Navigation Links
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(10, 6, 10, 6),
                  child: Text(
                    'MAIN NAVIGATION',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF94A3B8),
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                _buildNavItem(
                  key: const Key('coordinator_nav_overview'),
                  section: _CoordinatorSection.overview,
                  label: 'Overview',
                  icon: Icons.grid_view_rounded,
                  isDrawer: isDrawer,
                ),
                _buildNavItem(
                  key: const Key('coordinator_nav_requests'),
                  section: _CoordinatorSection.requests,
                  label: 'Requests',
                  icon: Icons.inbox_rounded,
                  badgeCount: _canViewRequests ? waitingCount : 0,
                  restricted: !_canViewRequests,
                  isDrawer: isDrawer,
                ),
                _buildNavItem(
                  key: const Key('coordinator_nav_doctors'),
                  section: _CoordinatorSection.doctors,
                  label: 'Doctors',
                  icon: Icons.medical_services_rounded,
                  restricted: !_canDentistView,
                  isDrawer: isDrawer,
                ),
                _buildNavItem(
                  key: const Key('coordinator_nav_clinics'),
                  section: _CoordinatorSection.clinics,
                  label: 'Clinics',
                  icon: Icons.local_hospital_rounded,
                  restricted: !(_canDentistView || _canReportView),
                  isDrawer: isDrawer,
                ),
                _buildNavItem(
                  key: const Key('coordinator_nav_patients'),
                  section: _CoordinatorSection.patients,
                  label: 'Patients',
                  icon: Icons.people_alt_rounded,
                  restricted: !_canPatientView,
                  isDrawer: isDrawer,
                ),
                _buildNavItem(
                  key: const Key('coordinator_nav_notifications'),
                  section: _CoordinatorSection.notifications,
                  label: 'Notifications',
                  icon: Icons.notifications_rounded,
                  badgeCount: unreadCount,
                  isDrawer: isDrawer,
                ),
                _buildNavItem(
                  key: const Key('coordinator_nav_profile'),
                  section: _CoordinatorSection.profile,
                  label: 'Profile',
                  icon: Icons.person_rounded,
                  isDrawer: isDrawer,
                ),
                if (_canAppointmentView || _canAssignView || _canReportView) ...[
                  const Padding(
                    padding: EdgeInsets.fromLTRB(10, 14, 10, 6),
                    child: Text(
                      'OPERATIONS',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF94A3B8),
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  if (_canAppointmentView || _canAssignView)
                    _buildNavItem(
                      key: const Key('coordinator_nav_appointments'),
                      section: _CoordinatorSection.appointments,
                      label: 'Appointments & Referrals',
                      icon: Icons.calendar_month_rounded,
                      isDrawer: isDrawer,
                    ),
                  if (_canAssignView)
                    _buildNavItem(
                      key: const Key('coordinator_nav_assignments'),
                      section: _CoordinatorSection.assignments,
                      label: 'Assignments',
                      icon: Icons.assignment_turned_in_rounded,
                      isDrawer: isDrawer,
                    ),
                  if (_canReportView)
                    _buildNavItem(
                      key: const Key('coordinator_nav_reports'),
                      section: _CoordinatorSection.reports,
                      label: 'Reports',
                      icon: Icons.analytics_rounded,
                      isDrawer: isDrawer,
                    ),
                ],
              ],
            ),
          ),

          // Footer account card + Sign out
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: _borderColor)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.1),
                      child: Text(
                        coordName.isNotEmpty ? coordName[0].toUpperCase() : 'C',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            coordName,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textDark,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            coordEmail,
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
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => _handleLogout(context),
                  icon: const Icon(Icons.logout_rounded,
                      size: 15, color: AppTheme.gsRed),
                  label: const Text(
                    'Sign out',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.gsRed,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFFECACA)),
                    backgroundColor: const Color(0xFFFEF2F2),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavItem({
    required Key key,
    required _CoordinatorSection section,
    required String label,
    required IconData icon,
    required bool isDrawer,
    int badgeCount = 0,
    bool restricted = false,
  }) {
    final isActive = _activeSection == section;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Material(
        color: isActive ? AppTheme.gsNavy : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(10),
          onTap: () => _selectSection(section, closeDrawer: isDrawer),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  restricted ? Icons.lock_outline_rounded : icon,
                  size: 18,
                  color: isActive
                      ? Colors.white
                      : (restricted
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF475569)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                      color: isActive
                          ? Colors.white
                          : (restricted
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF334155)),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (badgeCount > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: isActive ? Colors.white : AppTheme.gsRed,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      badgeCount > 99 ? '99+' : '$badgeCount',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: isActive ? AppTheme.gsNavy : Colors.white,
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

  Widget _buildTopHeader({
    required bool isDesktop,
    required double availableWidth,
    required int unreadCount,
    required int waitingCount,
  }) {
    final districts = _service.subAdminDistricts;
    final showDistrictInline = availableWidth >= 680;
    final coordName = _service.subAdminName.trim().isNotEmpty
        ? _service.subAdminName.trim()
        : 'Coordinator';

    return Container(
      key: const Key('coordinator_web_header'),
      height: 68,
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? 24 : 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _borderColor)),
      ),
      child: Row(
        children: [
          if (!isDesktop) ...[
            Builder(
              builder: (drawerCtx) => IconButton(
                key: const Key('coordinator_web_tablet_menu_btn'),
                icon: const Icon(Icons.menu_rounded, color: AppTheme.gsNavy),
                tooltip: 'Open Navigation',
                onPressed: () => Scaffold.of(drawerCtx).openDrawer(),
              ),
            ),
            const SizedBox(width: 4),
            const GsHealthLogo(
              height: 32,
              alignment: Alignment.centerLeft,
              responsive: false,
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _sectionTitle(_activeSection),
                  key: const Key('coordinator_web_header_title'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.gsNavy,
                    letterSpacing: -0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  _activeSection == _CoordinatorSection.overview
                      ? 'GS Health Administration · District Operations'
                      : 'Coordinator Dashboard  /  ${_sectionTitle(_activeSection)}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),

          if (showDistrictInline) ...[
            const SizedBox(width: 12),
            Flexible(
              flex: 0,
              child: Container(
                key: const Key('coordinator_web_assigned_district_badge'),
                constraints: const BoxConstraints(maxWidth: 280),
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: districts.isNotEmpty
                      ? const Color(0xFFF0F4FA)
                      : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: districts.isNotEmpty
                        ? const Color(0xFFCBD9EC)
                        : const Color(0xFFFECACA),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.location_on_rounded,
                      size: 14,
                      color: districts.isNotEmpty
                          ? AppTheme.gsNavy
                          : AppTheme.gsRed,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        'District: $_districtSummary',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: districts.isNotEmpty
                              ? AppTheme.gsNavy
                              : const Color(0xFF991B1B),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(width: 10),

          // Refresh
          IconButton(
            key: const Key('coordinator_web_refresh_btn'),
            icon: const Icon(Icons.refresh_rounded,
                color: AppTheme.gsNavy, size: 20),
            tooltip: 'Refresh Data',
            onPressed: _refreshOverviewData,
          ),

          // Notifications bell with badge
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                key: const Key('coordinator_web_notifications_btn'),
                icon: const Icon(Icons.notifications_none_rounded,
                    color: AppTheme.textDark, size: 22),
                tooltip: 'Notifications',
                onPressed: () =>
                    _selectSection(_CoordinatorSection.notifications),
              ),
              if (unreadCount > 0)
                Positioned(
                  right: 4,
                  top: 5,
                  child: IgnorePointer(
                    child: Container(
                      key: const Key('coordinator_web_unread_badge'),
                      constraints: const BoxConstraints(minWidth: 17),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: AppTheme.gsRed,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        unreadCount > 99 ? '99+' : '$unreadCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),

          const SizedBox(width: 4),

          // Profile action
          InkWell(
            key: const Key('coordinator_web_profile_btn'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => _selectSection(_CoordinatorSection.profile),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: AppTheme.gsNavy,
                    child: Text(
                      coordName.isNotEmpty ? coordName[0].toUpperCase() : 'C',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (availableWidth >= 820) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: Text(
                        coordName,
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
                ],
              ),
            ),
          ),

          const SizedBox(width: 6),

          // Logout action
          IconButton(
            key: const Key('coordinator_web_logout_btn'),
            icon: const Icon(Icons.logout_rounded,
                color: AppTheme.gsRed, size: 20),
            tooltip: 'Sign out',
            onPressed: () => _handleLogout(context),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveSectionBody({
    required List<PatientConsultationRequest> filteredRequests,
    required List<PatientConsultationRequest> waitingRequests,
    required List<AppNotificationModel> notifications,
  }) {
    switch (_activeSection) {
      case _CoordinatorSection.overview:
        return _buildOverviewSection(
          filteredRequests: filteredRequests,
          waitingRequests: waitingRequests,
          notifications: notifications,
        );
      case _CoordinatorSection.requests:
        return _buildRequestsSection(filteredRequests);
      case _CoordinatorSection.doctors:
        return _buildDoctorsSection();
      case _CoordinatorSection.clinics:
        return _buildClinicsSection();
      case _CoordinatorSection.patients:
        return _buildPatientsSection();
      case _CoordinatorSection.notifications:
        return _buildNotificationsSection(notifications);
      case _CoordinatorSection.profile:
        return _buildProfileSection();
      case _CoordinatorSection.appointments:
        return _buildAppointmentsSection();
      case _CoordinatorSection.assignments:
        return _buildAssignmentsSection(filteredRequests);
      case _CoordinatorSection.reports:
        return _buildReportsSection(filteredRequests);
    }
  }

  Widget _buildOverviewSection({
    required List<PatientConsultationRequest> filteredRequests,
    required List<PatientConsultationRequest> waitingRequests,
    required List<AppNotificationModel> notifications,
  }) {
    final filteredPatients = _service.getPatientsForCurrentRole();
    final filteredDoctors = _service.getDentistsForCurrentRole();
    final filteredClinics = _service.getClinicsForCurrentRole();
    final filteredReferrals = _service.getReferralsForCurrentRole();
    final assignedRequests = filteredRequests
        .where(CoordinatorRequestClassifier.isAssignedActive)
        .toList();
    final resolvedRequests = filteredRequests
        .where(CoordinatorRequestClassifier.isResolved)
        .toList();
    final unresolvedRequests = filteredRequests
        .where((r) =>
            !CoordinatorRequestClassifier.isResolved(r) &&
            !CoordinatorRequestClassifier.isCancelled(r))
        .toList();
    final completedAppointmentsCount = _overviewAppointments
        .where((a) => a.status.trim().toLowerCase() == 'completed')
        .length;
    final completedConsultations =
        resolvedRequests.length + completedAppointmentsCount;
    final recentAssignmentsCount = _service.assignmentHistory.isNotEmpty
        ? _service.assignmentHistory.length
        : assignedRequests.length;

    final stats = <CoordinatorStatCardItem>[
      CoordinatorStatCardItem(
        id: 'patients',
        label: 'Total Patients',
        value: _canPatientView ? filteredPatients.length : null,
        statusHint: _service.subAdminDistricts.isNotEmpty
            ? 'In assigned district'
            : 'District required',
        icon: Icons.people_outline_rounded,
        accentColor: AppTheme.gsNavy,
        restricted: !_canPatientView,
        onTap: () => _selectSection(_CoordinatorSection.patients),
      ),
      CoordinatorStatCardItem(
        id: 'doctors',
        label: 'Total Doctors',
        value: _canDentistView ? filteredDoctors.length : null,
        statusHint:
            '${filteredDoctors.where((d) => d.isAvailable).length} available now',
        icon: Icons.medical_services_outlined,
        accentColor: const Color(0xFF0369A1),
        restricted: !_canDentistView,
        onTap: () => _selectSection(_CoordinatorSection.doctors),
      ),
      CoordinatorStatCardItem(
        id: 'clinics',
        label: 'Total Clinics',
        value:
            (_canDentistView || _canReportView) ? filteredClinics.length : null,
        statusHint: 'District clinics',
        icon: Icons.local_hospital_outlined,
        accentColor: const Color(0xFF0F766E),
        restricted: !(_canDentistView || _canReportView),
        onTap: () => _selectSection(_CoordinatorSection.clinics),
      ),
      CoordinatorStatCardItem(
        id: 'appointments',
        label: 'Total Appointments',
        value: _canAppointmentView ? _overviewAppointments.length : null,
        statusHint: 'District scheduled',
        icon: Icons.calendar_today_outlined,
        accentColor: const Color(0xFF4338CA),
        restricted: !_canAppointmentView,
        onTap: () => _selectSection(_CoordinatorSection.appointments),
      ),
      CoordinatorStatCardItem(
        id: 'referrals',
        label: 'Total Referrals',
        value: _canAssignView ? filteredReferrals.length : null,
        statusHint: 'District referrals',
        icon: Icons.share_outlined,
        accentColor: const Color(0xFF7C3AED),
        restricted: !_canAssignView,
        onTap: () => _selectSection(_CoordinatorSection.appointments),
      ),
      CoordinatorStatCardItem(
        id: 'pending_requests',
        label: 'Pending Requests',
        value: _canViewRequests ? waitingRequests.length : null,
        statusHint: waitingRequests.isEmpty
            ? 'All requests matched'
            : 'Awaiting doctor match',
        icon: Icons.hourglass_bottom_rounded,
        accentColor: waitingRequests.isEmpty
            ? const Color(0xFF047857)
            : const Color(0xFFDC2626),
        restricted: !_canViewRequests,
        onTap: () {
          if (!_canViewRequests) {
            _showRestrictedMessage('requests');
            return;
          }
          setState(() {
            _requestFilter = CoordinatorRequestFilter.waitingForDoctor;
            _activeSection = _CoordinatorSection.requests;
          });
        },
      ),
      CoordinatorStatCardItem(
        id: 'assigned_requests',
        label: 'Assigned Requests',
        value: _canViewRequests ? assignedRequests.length : null,
        statusHint: 'Doctor assigned',
        icon: Icons.assignment_turned_in_outlined,
        accentColor: const Color(0xFF1D4ED8),
        restricted: !_canViewRequests,
        onTap: () {
          if (!_canViewRequests) {
            _showRestrictedMessage('requests');
            return;
          }
          setState(() {
            _requestFilter = CoordinatorRequestFilter.assigned;
            _activeSection = _CoordinatorSection.requests;
          });
        },
      ),
      CoordinatorStatCardItem(
        id: 'completed_consultations',
        label: 'Completed Consultations',
        value: (_canViewRequests || _canAppointmentView)
            ? completedConsultations
            : null,
        statusHint: 'Resolved & completed',
        icon: Icons.check_circle_outline_rounded,
        accentColor: const Color(0xFF047857),
        restricted: !(_canViewRequests || _canAppointmentView),
        onTap: () {
          if (!_canViewRequests) {
            _selectSection(_CoordinatorSection.appointments);
            return;
          }
          setState(() {
            _requestFilter = CoordinatorRequestFilter.resolved;
            _activeSection = _CoordinatorSection.requests;
          });
        },
      ),
      CoordinatorStatCardItem(
        id: 'unresolved_requests',
        label: 'Unresolved Requests',
        value: _canViewRequests ? unresolvedRequests.length : null,
        statusHint: 'Open in district',
        icon: Icons.pending_actions_rounded,
        accentColor: unresolvedRequests.isEmpty
            ? const Color(0xFF64748B)
            : const Color(0xFFB45309),
        restricted: !_canViewRequests,
        onTap: () => _selectSection(_CoordinatorSection.requests),
      ),
      CoordinatorStatCardItem(
        id: 'recent_assignments',
        label: 'Recent Assignments',
        value: _canAssignView ? recentAssignmentsCount : null,
        statusHint: 'Assignment history',
        icon: Icons.history_rounded,
        accentColor: AppTheme.gsNavy,
        restricted: !_canAssignView,
        onTap: () => _selectSection(_CoordinatorSection.assignments),
      ),
    ];

    return AdminWebCoordinatorOverviewPanel(
      isLoading: _isLoading,
      errorMessage: _errorMessage,
      onRetry: _refreshOverviewData,
      stats: stats,
      allRequests: filteredRequests,
      waitingRequests: waitingRequests,
      doctors: filteredDoctors,
      patients: filteredPatients,
      notifications: notifications,
      districtSummary: _districtSummary,
      hasAssignedDistrict: _service.subAdminDistricts.isNotEmpty,
      canViewRequests: _canViewRequests,
      canAssignDoctor: _canAssignCreate,
      canViewPatients: _canPatientView,
      canViewDoctors: _canDentistView,
      onOpenRequestsWithFilter: (filter) {
        if (!_canViewRequests) {
          _showRestrictedMessage('requests');
          return;
        }
        setState(() {
          _requestFilter = filter;
          _activeSection = _CoordinatorSection.requests;
        });
      },
      onAssignRequest: (req) => _showAssignDoctorModal(context, req),
      onUpdateStage: (req) => _showCoordinatorStageDialog(context, req),
      onOpenDoctors: () => _selectSection(_CoordinatorSection.doctors),
      onOpenNotifications: () =>
          _selectSection(_CoordinatorSection.notifications),
      onMarkAllNotificationsRead: () =>
          _service.markAllNotificationsRead('Sub-Admin'),
    );
  }

  // =========================================================================
  // SECTION: REQUESTS (Doctor Assignments & Inquiry Pool)
  // =========================================================================
  Widget _buildRequestsSection(List<PatientConsultationRequest> allRequests) {
    final rolePatients = _service.getPatientsForCurrentRole();
    final bucketed =
        CoordinatorRequestClassifier.filter(allRequests, _requestFilter);

    final filtered = bucketed.where((r) {
      final q = _requestSearch.trim().toLowerCase();
      if (q.isEmpty) return true;
      final pName = r.patientName.toLowerCase();
      final pCity = r.getDisplayCity(rolePatients).toLowerCase();
      final pPin = r.getDisplayPincode(rolePatients).toLowerCase();
      return pName.contains(q) ||
          r.problemDescription.toLowerCase().contains(q) ||
          r.problemCategory.toLowerCase().contains(q) ||
          pCity.contains(q) ||
          pPin.contains(q);
    }).toList();

    final counts = {
      CoordinatorRequestFilter.all: allRequests.length,
      CoordinatorRequestFilter.submitted: CoordinatorRequestClassifier.filter(
              allRequests, CoordinatorRequestFilter.submitted)
          .length,
      CoordinatorRequestFilter.waitingForDoctor:
          waitingConsultationRequests(allRequests).length,
      CoordinatorRequestFilter.contactingPatient:
          CoordinatorRequestClassifier.filter(
                  allRequests, CoordinatorRequestFilter.contactingPatient)
              .length,
      CoordinatorRequestFilter.doctorIdentified:
          CoordinatorRequestClassifier.filter(
                  allRequests, CoordinatorRequestFilter.doctorIdentified)
              .length,
      CoordinatorRequestFilter.assigned: allRequests
          .where(CoordinatorRequestClassifier.isAssignedActive)
          .length,
      CoordinatorRequestFilter.resolved:
          allRequests.where(CoordinatorRequestClassifier.isResolved).length,
      CoordinatorRequestFilter.closed: CoordinatorRequestClassifier.filter(
              allRequests, CoordinatorRequestFilter.closed)
          .length,
    };

    return SingleChildScrollView(
      key: const Key('coordinator_web_requests_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildFilterChip('All (${counts[CoordinatorRequestFilter.all]})',
                  CoordinatorRequestFilter.all),
              _buildFilterChip(
                  'Submitted (${counts[CoordinatorRequestFilter.submitted]})',
                  CoordinatorRequestFilter.submitted),
              _buildFilterChip(
                  'Pending (${counts[CoordinatorRequestFilter.waitingForDoctor]})',
                  CoordinatorRequestFilter.waitingForDoctor),
              _buildFilterChip(
                  'Contacting Patient (${counts[CoordinatorRequestFilter.contactingPatient]})',
                  CoordinatorRequestFilter.contactingPatient),
              _buildFilterChip(
                  'Doctor Identified (${counts[CoordinatorRequestFilter.doctorIdentified]})',
                  CoordinatorRequestFilter.doctorIdentified),
              _buildFilterChip(
                  'Assigned (${counts[CoordinatorRequestFilter.assigned]})',
                  CoordinatorRequestFilter.assigned),
              _buildFilterChip(
                  'Resolved (${counts[CoordinatorRequestFilter.resolved]})',
                  CoordinatorRequestFilter.resolved),
              _buildFilterChip(
                  'Closed (${counts[CoordinatorRequestFilter.closed]})',
                  CoordinatorRequestFilter.closed),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: 440,
            child: _buildSearchField(
              key: const Key('coordinator_web_requests_search'),
              hint: 'Search patient, problem, city, pincode...',
              onChanged: (v) => setState(() => _requestSearch = v),
            ),
          ),
          const SizedBox(height: 16),
          if (filtered.isEmpty)
            _buildCleanEmptyCard(
              icon: Icons.check_circle_outline_rounded,
              title: 'No matching consultation requests',
              subtitle:
                  'Try switching filters or clearing your search to view all district requests.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: filtered.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (ctx, idx) => _buildRequestCard(ctx, filtered[idx]),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, CoordinatorRequestFilter filter) {
    final selected = _requestFilter == filter;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: selected ? Colors.white : const Color(0xFF334155),
        ),
      ),
      selected: selected,
      selectedColor: AppTheme.gsNavy,
      backgroundColor: Colors.white,
      side: BorderSide(
        color: selected ? AppTheme.gsNavy : _borderColor,
      ),
      onSelected: (_) => setState(() => _requestFilter = filter),
    );
  }

  Widget _buildRequestCard(BuildContext ctx, PatientConsultationRequest req) {
    final isAssigned = CoordinatorRequestClassifier.hasAssignedDoctor(req);
    final pName = _canPatientView
        ? (req.patientName.trim().isNotEmpty ? req.patientName.trim() : 'Patient')
        : 'Authorized Patient';
    final displayCity = req.getDisplayCity(_service.allPatients);
    final displayPincode = req.getDisplayPincode(_service.allPatients);
    final district =
        req.district.trim().isNotEmpty ? req.district.trim() : displayCity;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isAssigned ? _borderColor : const Color(0xFFFECACA),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 17,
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
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pName,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${req.problemCategory} · Severity: ${req.severity}',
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
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isAssigned
                      ? const Color(0xFFDBEAFE)
                      : const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isAssigned ? 'Doctor Assigned' : 'Waiting for Doctor',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isAssigned
                        ? const Color(0xFF1D4ED8)
                        : const Color(0xFFB45309),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            req.problemDescription,
            style: const TextStyle(fontSize: 13, color: Color(0xFF334155)),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              if (district.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.location_on_outlined,
                        size: 14, color: Color(0xFF64748B)),
                    const SizedBox(width: 4),
                    Text(
                      '$district${displayPincode.isNotEmpty ? ' ($displayPincode)' : ''}',
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              if (_canPatientView && req.patientPhone.trim().isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.phone_outlined,
                        size: 14, color: Color(0xFF64748B)),
                    const SizedBox(width: 4),
                    SingleLinePhoneText(
                      req.patientPhone,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
            ],
          ),
          if (isAssigned) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F4FA),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFD5E1F2)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded,
                      color: AppTheme.gsNavy, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Assigned Doctor: ${req.assignedDoctorName ?? 'Specialist'} (${req.assignedDoctorSpecialty ?? 'Dental Specialist'})',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.gsNavy,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_canAssignCreate || _canProblemUpdate) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_canAssignCreate)
                  ElevatedButton.icon(
                    onPressed: () => _showAssignDoctorModal(ctx, req),
                    icon: Icon(
                      isAssigned
                          ? Icons.swap_horiz_rounded
                          : Icons.person_pin_rounded,
                      size: 16,
                    ),
                    label: Text(
                      isAssigned ? 'Change Doctor' : 'Assign Doctor',
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                if (_canAssignCreate)
                  OutlinedButton.icon(
                    key: Key('sub_admin_coord_status_${req.id}'),
                    onPressed: () => _showCoordinatorStageDialog(ctx, req),
                    icon: const Icon(Icons.track_changes_rounded, size: 15),
                    label: const Text(
                      'Update Stage',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      side: const BorderSide(color: _borderColor),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                if (_canProblemUpdate)
                  TextButton.icon(
                    onPressed: () async {
                      await _service.markAdminReviewed(req.id);
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                            content: Text('Marked as reviewed.'),
                            backgroundColor: AppTheme.gsNavy,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.check_rounded, size: 15),
                    label: const Text(
                      'Mark Reviewed',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF047857),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // =========================================================================
  // SECTION: DOCTORS & CLINICS
  // =========================================================================
  Widget _buildDoctorsSection() {
    final allDoctors = _service.getDentistsForCurrentRole();
    final doctors = allDoctors.where((d) {
      final q = _doctorSearch.trim().toLowerCase();
      final matchesSearch = q.isEmpty ||
          d.name.toLowerCase().contains(q) ||
          d.specialty.toLowerCase().contains(q) ||
          d.clinicName.toLowerCase().contains(q) ||
          d.city.toLowerCase().contains(q);
      if (!matchesSearch) return false;
      if (_doctorFilter == 'available') return d.isAvailable;
      if (_doctorFilter == 'pending') return isPendingVerificationDoctor(d);
      return true;
    }).toList();

    final clinics = _service.getClinicsForCurrentRole();

    return SingleChildScrollView(
      key: const Key('coordinator_web_doctors_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 360,
                child: _buildSearchField(
                  key: const Key('coordinator_web_doctors_search'),
                  hint: 'Search doctors by name, specialty, clinic, city...',
                  onChanged: (v) => setState(() => _doctorSearch = v),
                ),
              ),
              ChoiceChip(
                label: Text('All (${allDoctors.length})'),
                selected: _doctorFilter == 'all',
                selectedColor: AppTheme.gsNavy,
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _doctorFilter == 'all'
                      ? Colors.white
                      : const Color(0xFF334155),
                ),
                onSelected: (_) => setState(() => _doctorFilter = 'all'),
              ),
              ChoiceChip(
                label: Text(
                    'Available (${allDoctors.where((d) => d.isAvailable).length})'),
                selected: _doctorFilter == 'available',
                selectedColor: AppTheme.gsNavy,
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _doctorFilter == 'available'
                      ? Colors.white
                      : const Color(0xFF334155),
                ),
                onSelected: (_) => setState(() => _doctorFilter = 'available'),
              ),
              ChoiceChip(
                label: Text(
                    'Pending Verification (${allDoctors.where(isPendingVerificationDoctor).length})'),
                selected: _doctorFilter == 'pending',
                selectedColor: AppTheme.gsNavy,
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _doctorFilter == 'pending'
                      ? Colors.white
                      : const Color(0xFF334155),
                ),
                onSelected: (_) => setState(() => _doctorFilter = 'pending'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (doctors.isEmpty)
            _buildCleanEmptyCard(
              icon: Icons.medical_services_outlined,
              title: 'No doctors found',
              subtitle:
                  'No registered doctors match the current search or filter.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: doctors.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, idx) {
                final d = doctors[idx];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _borderColor),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppTheme.gsNavy.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.medical_services_rounded,
                            color: AppTheme.gsNavy, size: 19),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              d.name,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textDark,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${d.specialty}${d.clinicName.isNotEmpty ? ' · ${d.clinicName}' : ''}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF475569),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${d.city}${d.pincode.isNotEmpty ? ' (${d.pincode})' : ''}${d.phone.isNotEmpty ? ' · ${d.phone}' : ''}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF64748B),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: d.verificationStatus.toUpperCase() ==
                                          'VERIFIED' ||
                                      d.verificationStatus.toUpperCase() ==
                                          'APPROVED'
                                  ? const Color(0xFFDBEAFE)
                                  : const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              d.verificationStatus.replaceAll('_', ' '),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: d.verificationStatus.toUpperCase() ==
                                            'VERIFIED' ||
                                        d.verificationStatus.toUpperCase() ==
                                            'APPROVED'
                                    ? const Color(0xFF1D4ED8)
                                    : const Color(0xFFB45309),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: d.isAvailable
                                  ? const Color(0xFFD1FAE5)
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              d.isAvailable ? 'Available' : d.status,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: d.isAvailable
                                    ? const Color(0xFF047857)
                                    : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_canDentistManage) ...[
                        const SizedBox(width: 6),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded,
                              color: AppTheme.gsRed, size: 20),
                          tooltip: 'Delete Doctor',
                          onPressed: () => _confirmDeleteDoctor(d),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          const SizedBox(height: 24),
          Text(
            'Registered Clinics (${clinics.length})',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(height: 10),
          if (clinics.isEmpty)
            _buildCleanEmptyCard(
              icon: Icons.local_hospital_outlined,
              title: 'No clinics registered',
              subtitle: 'Registered clinics will appear here.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: clinics.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final c = clinics[idx];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _borderColor),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDFA),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: const Icon(Icons.local_hospital_rounded,
                            color: Color(0xFF0F766E), size: 18),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.clinicName,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textDark,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              [
                                if (c.city.trim().isNotEmpty) c.city.trim(),
                                if (c.clinicAddress.trim().isNotEmpty)
                                  c.clinicAddress.trim()
                                else if (c.location.trim().isNotEmpty)
                                  c.location.trim(),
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
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  void _confirmDeleteDoctor(DoctorModel d) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Delete ${d.name}?',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        content: Text(
            'Are you sure you want to delete ${d.name} (${d.specialty}) from the platform?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gsRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.of(dialogCtx).pop();
              await _service.deleteDoctor(d.id);
              if (mounted) {
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('${d.name} deleted successfully.'),
                    backgroundColor: AppTheme.gsRed,
                  ),
                );
              }
            },
            child: const Text('Delete Doctor'),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // SECTION: CLINICS (District Scoped)
  // =========================================================================
  Widget _buildClinicsSection() {
    final allDistrictClinics = _service.getClinicsForCurrentRole();
    final districtDoctors = _service.getDentistsForCurrentRole();
    final q = _clinicSearch.trim().toLowerCase();
    final clinics = allDistrictClinics.where((c) {
      if (q.isEmpty) return true;
      return c.clinicName.toLowerCase().contains(q) ||
          c.location.toLowerCase().contains(q) ||
          c.clinicAddress.toLowerCase().contains(q) ||
          c.city.toLowerCase().contains(q) ||
          c.district.toLowerCase().contains(q);
    }).toList();

    return SingleChildScrollView(
      key: const Key('coordinator_web_clinics_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 420,
            child: _buildSearchField(
              key: const Key('coordinator_web_clinics_search'),
              hint: 'Search clinics by name, location, city...',
              onChanged: (v) => setState(() => _clinicSearch = v),
            ),
          ),
          const SizedBox(height: 16),
          if (clinics.isEmpty)
            _buildCleanEmptyCard(
              icon: Icons.local_hospital_outlined,
              title: 'No clinics in your assigned district',
              subtitle:
                  'Clinics belonging to $_districtSummary will appear here.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: clinics.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, idx) {
                final c = clinics[idx];
                final assocDocs = districtDoctors
                    .where((d) =>
                        (d.clinicId.isNotEmpty && d.clinicId == c.id) ||
                        (d.clinicName.isNotEmpty &&
                            d.clinicName.toLowerCase() ==
                                c.clinicName.toLowerCase()))
                    .toList();
                final docCount = assocDocs.isNotEmpty
                    ? assocDocs.length
                    : c.associatedDoctorsCount;
                final loc = [
                  if (c.city.trim().isNotEmpty) c.city.trim(),
                  if (c.clinicAddress.trim().isNotEmpty)
                    c.clinicAddress.trim()
                  else if (c.location.trim().isNotEmpty)
                    c.location.trim(),
                ].join(' · ');

                return Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _borderColor),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDFA),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.local_hospital_rounded,
                            color: Color(0xFF0F766E), size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.clinicName,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.textDark,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (loc.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                loc,
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFF475569)),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            if (c.phone.trim().isNotEmpty ||
                                c.email.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if (c.phone.trim().isNotEmpty) c.phone.trim(),
                                  if (c.email.trim().isNotEmpty) c.email.trim(),
                                ].join(' · '),
                                style: const TextStyle(
                                    fontSize: 11.5, color: Color(0xFF64748B)),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            const SizedBox(height: 6),
                            Text(
                              assocDocs.isNotEmpty
                                  ? 'Associated Doctors ($docCount): ${assocDocs.map((d) => d.name).join(', ')}'
                                  : 'Associated Doctors: $docCount',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.gsNavy,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: c.verified ||
                                  c.verificationStatus.toUpperCase() ==
                                      'VERIFIED' ||
                                  c.verificationStatus.toUpperCase() ==
                                      'APPROVED'
                              ? const Color(0xFFD1FAE5)
                              : const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          c.verificationStatus.isNotEmpty
                              ? c.verificationStatus.replaceAll('_', ' ')
                              : (c.verified ? 'VERIFIED' : 'PENDING'),
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: c.verified ||
                                    c.verificationStatus.toUpperCase() ==
                                        'VERIFIED' ||
                                    c.verificationStatus.toUpperCase() ==
                                        'APPROVED'
                                ? const Color(0xFF047857)
                                : const Color(0xFFB45309),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // =========================================================================
  // SECTION: PATIENTS (District Scoped)
  // =========================================================================
  Widget _buildPatientsSection() {
    final hasAssignedDistricts = _service.subAdminAssignedDistrictIds.isNotEmpty;
    final allDistrictPatients = _service.getPatientsForCurrentRole();
    final patients = allDistrictPatients.where((p) {
      if (_patientStatusFilter != 'all') {
        final st = p.trackingStatus.trim().toLowerCase();
        if (_patientStatusFilter == 'assigned' && !st.contains('assign')) {
          return false;
        }
        if (_patientStatusFilter == 'completed' && !st.contains('complet')) {
          return false;
        }
        if (_patientStatusFilter == 'active' &&
            (st.contains('complet') || p.isAccountDeleted)) {
          return false;
        }
      }
      final q = _patientSearch.trim().toLowerCase();
      if (q.isEmpty) return true;
      return p.name.toLowerCase().contains(q) ||
          p.email.toLowerCase().contains(q) ||
          p.phone.toLowerCase().contains(q) ||
          p.city.toLowerCase().contains(q) ||
          (p.district ?? '').toLowerCase().contains(q) ||
          p.state.toLowerCase().contains(q) ||
          p.pincode.toLowerCase().contains(q);
    }).toList();

    return SingleChildScrollView(
      key: const Key('coordinator_web_patients_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 380,
                child: _buildSearchField(
                  key: const Key('sub_admin_patients_search_field'),
                  hint: 'Search patients by name, email, phone, district...',
                  onChanged: (v) => setState(() => _patientSearch = v),
                ),
              ),
              for (final entry in const [
                ('all', 'All'),
                ('active', 'Active'),
                ('assigned', 'Assigned'),
                ('completed', 'Completed'),
              ])
                ChoiceChip(
                  label: Text(entry.$2),
                  selected: _patientStatusFilter == entry.$1,
                  selectedColor: AppTheme.gsNavy,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _patientStatusFilter == entry.$1
                        ? Colors.white
                        : const Color(0xFF334155),
                  ),
                  onSelected: (_) =>
                      setState(() => _patientStatusFilter = entry.$1),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (!hasAssignedDistricts)
            _buildCleanEmptyCard(
              icon: Icons.location_off_outlined,
              title: 'No district assigned',
              subtitle:
                  'Contact Main Admin to assign your district jurisdiction before viewing patients.',
            )
          else if (patients.isEmpty)
            _buildCleanEmptyCard(
              icon: Icons.people_outline_rounded,
              title: 'No patients found',
              subtitle:
                  'No patients in your assigned district match your search.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: patients.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, idx) {
                final p = patients[idx];
                final resolved = _service.resolvePatientDistrictStrict(
                  districtId: p.districtId,
                  district: p.district,
                  city: p.city,
                  state: p.state,
                  pincode: p.pincode,
                );
                final distText = resolved.isVerified &&
                        (resolved.districtName ?? '').isNotEmpty
                    ? '${resolved.districtName}${(resolved.state ?? '').isNotEmpty ? ', ${resolved.state}' : ''}'
                    : p.city;

                return Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: Key('sub_admin_patient_card_${p.id}'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PatientDetailsScreen(patient: p),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _borderColor),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor:
                                AppTheme.gsNavy.withValues(alpha: 0.08),
                            child: Text(
                              p.name.isNotEmpty
                                  ? p.name[0].toUpperCase()
                                  : 'P',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.name.isNotEmpty
                                      ? p.name
                                      : 'Registered Patient',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textDark,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    if (p.email.isNotEmpty) p.email,
                                    if (p.phone.isNotEmpty) p.phone,
                                  ].join(' · '),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (distText.isNotEmpty)
                                  Text(
                                    '$distText${p.pincode.isNotEmpty ? ' (${p.pincode})' : ''}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.gsNavy,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              color: AppTheme.gsNavy, size: 20),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // =========================================================================
  // SECTION: NOTIFICATIONS
  // =========================================================================
  Widget _buildNotificationsSection(List<AppNotificationModel> notifications) {
    final unreadCount = notifications.where((n) => !n.isRead).length;
    return SingleChildScrollView(
      key: const Key('coordinator_web_notifications_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _borderColor),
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
                      const Text(
                        'Coordinator Notifications',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      Text(
                        unreadCount > 0
                            ? '$unreadCount unread notification${unreadCount == 1 ? '' : 's'}'
                            : 'All caught up',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                if (unreadCount > 0)
                  ElevatedButton.icon(
                    key: const Key('coordinator_web_mark_all_read_btn'),
                    onPressed: () =>
                        _service.markAllNotificationsRead('Sub-Admin'),
                    icon: const Icon(Icons.done_all_rounded, size: 16),
                    label: const Text('Mark all read'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            const Divider(height: 1, color: _borderColor),
            if (notifications.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    'No notifications yet.',
                    style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                  ),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: notifications.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: _borderColor),
                itemBuilder: (_, i) {
                  final n = notifications[i];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: n.isRead
                            ? const Color(0xFFF1F5F9)
                            : const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        n.isRead
                            ? Icons.notifications_none_rounded
                            : Icons.notifications_active_rounded,
                        color:
                            n.isRead ? const Color(0xFF64748B) : AppTheme.gsRed,
                        size: 18,
                      ),
                    ),
                    title: Text(
                      n.title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            n.isRead ? FontWeight.w600 : FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                    ),
                    subtitle: Text(
                      n.message,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF475569),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // SECTION: PROFILE
  // =========================================================================
  Widget _buildProfileSection() {
    final name = _service.subAdminName.trim().isNotEmpty
        ? _service.subAdminName.trim()
        : 'Coordinator';
    final email = _service.subAdminEmail.trim().isNotEmpty
        ? _service.subAdminEmail.trim()
        : 'No email configured';
    final perms = _service.subAdminPermissions;
    final districts = _service.subAdminDistricts;

    return SingleChildScrollView(
      key: const Key('coordinator_web_profile_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.1),
                    child: const Icon(Icons.verified_user_rounded,
                        color: AppTheme.gsNavy, size: 26),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.gsNavy,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          email,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF64748B),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const Divider(height: 1, color: _borderColor),
              const SizedBox(height: 16),
              const Text(
                'Assigned Districts',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                ),
              ),
              const SizedBox(height: 8),
              if (districts.isEmpty)
                const Text(
                  'No district assigned yet. Contact Main Admin.',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF991B1B)),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: districts.map((d) {
                    final dName = (d['name'] ?? 'District').toString();
                    final dState = (d['state'] ?? '').toString().trim();
                    final label =
                        dState.isNotEmpty ? '$dName ($dState)' : dName;
                    return Chip(
                      avatar: const Icon(Icons.location_on_rounded,
                          size: 15, color: AppTheme.gsNavy),
                      label: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      backgroundColor: const Color(0xFFF0F4FA),
                      side: const BorderSide(color: Color(0xFFD5E1F2)),
                    );
                  }).toList(),
                ),
              const SizedBox(height: 18),
              Text(
                'Granted Permissions (${perms.length})',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                ),
              ),
              const SizedBox(height: 8),
              if (perms.isEmpty)
                const Text(
                  'No module permissions assigned. Contact Primary Admin.',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: perms
                      .map(
                        (p) => Chip(
                          label: Text(
                            p,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.gsNavy,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          backgroundColor: const Color(0xFFF8FAFC),
                          side: const BorderSide(color: _borderColor),
                          visualDensity: VisualDensity.compact,
                        ),
                      )
                      .toList(),
                ),
              const SizedBox(height: 22),
              OutlinedButton.icon(
                onPressed: () => _handleLogout(context),
                icon: const Icon(Icons.logout_rounded,
                    color: AppTheme.gsRed, size: 18),
                label: const Text(
                  'Sign out of Coordinator Portal',
                  style: TextStyle(
                    color: AppTheme.gsRed,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppTheme.gsRed),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // SECTION: APPOINTMENTS & REFERRALS
  // =========================================================================
  Widget _buildAppointmentsSection() {
    final canViewPhone = _canPatientView;
    final referrals = _canAssignView
        ? _service.getReferralsForCurrentRole()
        : const <dynamic>[];
    return SingleChildScrollView(
      key: const Key('coordinator_web_appointments_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_canAppointmentView) ...[
            AdminGlobalVisitsCalendarSection(
              appointments: _overviewAppointments,
              clinics: _service.getClinicsForCurrentRole(),
              doctors: _service.getDentistsForCurrentRole(),
              patients: _service.getPatientsForCurrentRole(),
              referrals: _service.getReferralsForCurrentRole(),
              isSubAdmin: true,
              assignedDistricts: _service.subAdminDistricts,
              canViewPatientContact: canViewPhone,
            ),
            const SizedBox(height: 14),
            if (_overviewAppointments.isEmpty)
              _buildCleanEmptyCard(
                icon: Icons.calendar_month_outlined,
                title: 'No appointments yet',
                subtitle:
                    'Scheduled appointments in your assigned district will appear here.',
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _overviewAppointments.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (ctx, i) {
                  final a = _overviewAppointments[i];
                  return Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _borderColor),
                    ),
                    child: ListTile(
                      title: Text(
                        a.patientName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      subtitle: Text(
                        [
                          if (a.dateRaw.isNotEmpty) a.dateRaw,
                          if (a.timeSlot.isNotEmpty) a.timeSlot,
                          if (a.dentistName.isNotEmpty) a.dentistName,
                          if (canViewPhone && a.phone.isNotEmpty) a.phone,
                        ].join(' · '),
                      ),
                      trailing: Text(
                        a.status.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      onTap: () => showAdminAppointmentDetailsSheet(
                        context,
                        a,
                        canViewPhone: canViewPhone,
                      ),
                    ),
                  );
                },
              ),
          ],
          const SizedBox(height: 24),
          Text(
            'District Referrals (${referrals.length})',
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(height: 10),
          if (referrals.isEmpty)
            _buildCleanEmptyCard(
              icon: Icons.share_outlined,
              title: 'No referrals in your assigned district',
              subtitle:
                  'Doctor and patient referrals belonging to $_districtSummary will appear here.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: referrals.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final ref = referrals[i];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _borderColor),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ref.referredPatientName.isNotEmpty
                                  ? ref.referredPatientName
                                  : 'Referred Patient',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.gsNavy,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              [
                                if (ref.doctorName.isNotEmpty)
                                  'Doctor: ${ref.doctorName}',
                                if (ref.referredPatientCity.isNotEmpty)
                                  ref.referredPatientCity,
                              ].join(' · '),
                              style: const TextStyle(
                                  fontSize: 12, color: Color(0xFF64748B)),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDBEAFE),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          ref.status.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1D4ED8),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // =========================================================================
  // SECTION: ASSIGNMENTS & ASSIGNMENT HISTORY
  // =========================================================================
  Widget _buildAssignmentsSection(
      List<PatientConsultationRequest> filteredRequests) {
    final activeAssigned = filteredRequests
        .where(CoordinatorRequestClassifier.isAssignedActive)
        .toList();
    final history = _service.assignmentHistory;

    return SingleChildScrollView(
      key: const Key('coordinator_web_assignments_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Current District Assignments (${activeAssigned.length})',
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(height: 10),
          if (activeAssigned.isEmpty)
            _buildCleanEmptyCard(
              icon: Icons.assignment_turned_in_outlined,
              title: 'No active assignments',
              subtitle:
                  'Assigned patient-doctor cases in $_districtSummary will appear here.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: activeAssigned.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, i) =>
                  _buildRequestCard(ctx, activeAssigned[i]),
            ),
          const SizedBox(height: 24),
          Text(
            'Assignment History (${history.length})',
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(height: 10),
          if (history.isEmpty)
            _buildCleanEmptyCard(
              icon: Icons.history_rounded,
              title: 'No assignment history yet',
              subtitle:
                  'Completed and reassigned audit records for your district will appear here.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: history.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final h = history[i];
                final pName =
                    (h['patient_name'] ?? h['patientName'] ?? 'Patient')
                        .toString();
                final dName =
                    (h['doctor_name'] ?? h['doctorName'] ?? 'Doctor')
                        .toString();
                final st =
                    (h['status'] ?? h['assignment_status'] ?? 'ASSIGNED')
                        .toString();
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _borderColor),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$pName → $dName',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textDark,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        st.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // =========================================================================
  // SECTION: REPORTS
  // =========================================================================
  Widget _buildReportsSection(List<PatientConsultationRequest> roleRequests) {
    final rolePatients = _service.getPatientsForCurrentRole();
    final roleDoctors = _service.getDentistsForCurrentRole();
    final assignedCount = roleRequests
        .where(CoordinatorRequestClassifier.hasAssignedDoctor)
        .length;

    return SingleChildScrollView(
      key: const Key('coordinator_web_reports_view'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'District Operations Summary',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: [
              _buildReportTile('Total Patients', '${rolePatients.length}',
                  Icons.people_alt_rounded, AppTheme.gsNavy),
              _buildReportTile('Verified Doctors', '${roleDoctors.length}',
                  Icons.medical_services_rounded, const Color(0xFF0369A1)),
              _buildReportTile('Total Requests', '${roleRequests.length}',
                  Icons.inbox_rounded, const Color(0xFFB45309)),
              _buildReportTile('Assigned Referrals', '$assignedCount',
                  Icons.assignment_turned_in_rounded, const Color(0xFF047857)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReportTile(
      String title, String value, IconData icon, Color color) {
    return Container(
      width: 240,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
              Icon(icon, color: color, size: 18),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // SHARED UI HELPERS & COORDINATOR ACTION MODALS
  // =========================================================================
  Widget _buildSearchField({
    required Key key,
    required String hint,
    required ValueChanged<String> onChanged,
  }) {
    return TextField(
      key: key,
      onChanged: onChanged,
      style: const TextStyle(
        color: Color(0xFF0F172A),
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
      ),
      cursorColor: AppTheme.gsNavy,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search_rounded, size: 18),
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.5),
        ),
      ),
    );
  }

  Widget _buildCleanEmptyCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderColor),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: const Color(0xFF64748B), size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textDark,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12.5,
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

  Widget _buildNoPermissionsRestrictedState() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(
                  color: Color(0xFFFEE2E2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.lock_person_rounded,
                    size: 36, color: AppTheme.gsRed),
              ),
              const SizedBox(height: 14),
              const Text(
                'No Modules Assigned',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Your Coordinator account is active, but no module permissions are currently configured. Please contact Main Admin.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF64748B),
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Refresh Permissions'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                ),
                onPressed: _refreshOverviewData,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static bool _isLockedAssignmentStatus(String rawStatus) {
    final normalized = rawStatus.trim().toUpperCase().replaceAll(' ', '_');
    return normalized == 'COMPLETED' ||
        normalized == 'CLOSED' ||
        normalized == 'CANCELLED' ||
        normalized == 'CANCELED' ||
        normalized == 'RESOLVED' ||
        normalized == 'DENTIST_ACCEPTED' ||
        normalized == 'CONFIRMED';
  }

  static bool _isDoctorEligibleForAssignment(DoctorModel d) {
    if (d.isAccountDeleted) return false;
    final v = d.verificationStatus.trim().toUpperCase();
    return v == 'APPROVED' || v == 'VERIFIED';
  }

  Future<void> _showCoordinatorStageDialog(
    BuildContext ctx,
    PatientConsultationRequest req,
  ) async {
    String selectedStage =
        PatientProblemService.coordinatorLifecycleStages.first;
    final noteCtrl = TextEditingController();
    await showDialog<void>(
      context: ctx,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDialogState) => AlertDialog(
          title: Text(
            'Update Status · ${req.patientName}',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedStage,
                decoration:
                    const InputDecoration(labelText: 'Coordinator Stage'),
                items: PatientProblemService.coordinatorLifecycleStages
                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                    .toList(),
                onChanged: (v) =>
                    setDialogState(() => selectedStage = v ?? selectedStage),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Follow-up Note (Optional)',
                  hintText: 'Phone call outcome / specialist matched',
                ),
                maxLines: 2,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final res = await _service.updateCoordinatorRequestStatus(
                  requestId: req.id,
                  status: selectedStage,
                  followUpNote: noteCtrl.text.trim(),
                );
                final ok = res['success'] == true;
                if (ok && dCtx.mounted) Navigator.of(dCtx).pop();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        ok
                            ? 'Status updated to $selectedStage'
                            : (res['message']?.toString() ??
                                'Failed to update status'),
                      ),
                      backgroundColor: ok ? AppTheme.gsNavy : AppTheme.gsRed,
                    ),
                  );
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAssignDoctorModal(
    BuildContext context,
    PatientConsultationRequest req,
  ) {
    if (_isLockedAssignmentStatus(req.status)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Cannot assign or reassign this request because its status is "${req.status}".'),
          backgroundColor: AppTheme.gsRed,
        ),
      );
      return;
    }

    final eligibleAllDoctors =
        _service.allDoctors.where(_isDoctorEligibleForAssignment).toList();
    DoctorModel? selectedDoctor =
        eligibleAllDoctors.isNotEmpty ? eligibleAllDoctors.first : null;
    String searchKeyword = '';
    String pincodeFilter = req.getDisplayPincode(_service.allPatients);
    final pincodeCtrl = TextEditingController(text: pincodeFilter);
    final notesCtrl = TextEditingController(
        text: 'Assigned for specialized medical evaluation.');
    bool isSubmitting = false;
    bool confirmUnavailableChecked = false;

    showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final doctors = eligibleAllDoctors.where((d) {
              final search = searchKeyword.toLowerCase();
              final matchesKeyword = search.isEmpty ||
                  d.name.toLowerCase().contains(search) ||
                  d.specialty.toLowerCase().contains(search) ||
                  d.clinicName.toLowerCase().contains(search) ||
                  d.city.toLowerCase().contains(search);
              final matchesPincode = pincodeFilter.isEmpty ||
                  d.pincode.contains(pincodeFilter.trim());
              return matchesKeyword &&
                  (pincodeFilter.isEmpty || matchesPincode);
            }).toList();

            final displayCity = req.getDisplayCity(_service.allPatients);
            final displayPincode = req.getDisplayPincode(_service.allPatients);
            final isSelectedDocUnavailable =
                selectedDoctor != null && !selectedDoctor!.isAvailable;

            return Dialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              child: Container(
                constraints:
                    const BoxConstraints(maxWidth: 540, maxHeight: 660),
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Assign Doctor to Patient',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.of(dialogCtx).pop(),
                        ),
                      ],
                    ),
                    const Divider(),
                    Text(
                      'Patient: ${req.patientName} · City: $displayCity ($displayPincode)',
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            onChanged: (v) =>
                                setModalState(() => searchKeyword = v),
                            decoration: InputDecoration(
                              hintText: 'Search doctor, specialty...',
                              prefixIcon:
                                  const Icon(Icons.search_rounded, size: 16),
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 120,
                          child: TextField(
                            controller: pincodeCtrl,
                            onChanged: (v) =>
                                setModalState(() => pincodeFilter = v),
                            decoration: InputDecoration(
                              hintText: 'Pincode',
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: doctors.isEmpty
                          ? const Center(
                              child: Text(
                                'No eligible verified doctors found.',
                                style: TextStyle(
                                    fontSize: 12.5, color: Color(0xFF64748B)),
                              ),
                            )
                          : ListView.separated(
                              itemCount: doctors.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (c, i) {
                                final doc = doctors[i];
                                final isSelected = selectedDoctor?.id == doc.id;
                                return InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => setModalState(() {
                                    selectedDoctor = doc;
                                    confirmUnavailableChecked = false;
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? const Color(0xFFF0F4FA)
                                          : const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: isSelected
                                            ? AppTheme.gsNavy
                                            : _borderColor,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          isSelected
                                              ? Icons.radio_button_checked
                                              : Icons.radio_button_off,
                                          color: isSelected
                                              ? AppTheme.gsNavy
                                              : const Color(0xFF94A3B8),
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                doc.name,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13,
                                                ),
                                              ),
                                              Text(
                                                '${doc.specialty} · ${doc.clinicName} (${doc.city} - ${doc.pincode})',
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: Color(0xFF64748B),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 10),
                    if (isSelectedDocUnavailable) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Warning: ${selectedDoctor!.name} is currently unavailable (${selectedDoctor!.status}).',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF92400E),
                              ),
                            ),
                            CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: confirmUnavailableChecked,
                              onChanged: isSubmitting
                                  ? null
                                  : (v) => setModalState(() =>
                                      confirmUnavailableChecked = v == true),
                              title: const Text(
                                'Proceed despite unavailable status',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF78350F),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    TextField(
                      controller: notesCtrl,
                      decoration: InputDecoration(
                        labelText: 'Admin Referral Notes',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.chat_rounded, size: 15),
                            label: const Text('WhatsApp'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              side: const BorderSide(color: AppTheme.gsNavy),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                            ),
                            onPressed: (selectedDoctor == null ||
                                    isSubmitting ||
                                    (isSelectedDocUnavailable &&
                                        !confirmUnavailableChecked))
                                ? null
                                : () => _submitAssignment(
                                      dialogCtx: dialogCtx,
                                      req: req,
                                      doctor: selectedDoctor!,
                                      notes: notesCtrl.text.trim(),
                                      confirmUnavailable:
                                          confirmUnavailableChecked,
                                      channel: 'whatsapp',
                                      setSubmitting: (v) =>
                                          setModalState(() => isSubmitting = v),
                                    ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.sms_rounded, size: 15),
                            label: const Text('SMS'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              side: const BorderSide(color: AppTheme.gsNavy),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                            ),
                            onPressed: (selectedDoctor == null ||
                                    isSubmitting ||
                                    (isSelectedDocUnavailable &&
                                        !confirmUnavailableChecked))
                                ? null
                                : () => _submitAssignment(
                                      dialogCtx: dialogCtx,
                                      req: req,
                                      doctor: selectedDoctor!,
                                      notes: notesCtrl.text.trim(),
                                      confirmUnavailable:
                                          confirmUnavailableChecked,
                                      channel: 'sms',
                                      setSubmitting: (v) =>
                                          setModalState(() => isSubmitting = v),
                                    ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                vertical: 11, horizontal: 16),
                          ),
                          onPressed: (selectedDoctor == null ||
                                  isSubmitting ||
                                  (isSelectedDocUnavailable &&
                                      !confirmUnavailableChecked))
                              ? null
                              : () => _submitAssignment(
                                    dialogCtx: dialogCtx,
                                    req: req,
                                    doctor: selectedDoctor!,
                                    notes: notesCtrl.text.trim(),
                                    confirmUnavailable:
                                        confirmUnavailableChecked,
                                    channel: 'direct',
                                    setSubmitting: (v) =>
                                        setModalState(() => isSubmitting = v),
                                  ),
                          child: isSubmitting
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Assign',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _submitAssignment({
    required BuildContext dialogCtx,
    required PatientConsultationRequest req,
    required DoctorModel doctor,
    required String notes,
    required bool confirmUnavailable,
    required String channel,
    required ValueChanged<bool> setSubmitting,
  }) async {
    setSubmitting(true);
    final assignRes = await _service.assignDoctorToRequest(
      requestId: req.id,
      doctor: doctor,
      adminNotes: notes,
      confirmUnavailable: confirmUnavailable,
    );
    setSubmitting(false);

    if (assignRes['success'] != true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content:
                Text((assignRes['message'] ?? 'Failed to assign doctor.').toString()),
            backgroundColor: AppTheme.gsRed,
          ),
        );
      }
      return;
    }

    String rawPhone = req.patientPhone.replaceAll(RegExp(r'[^0-9]'), '');
    if (rawPhone.startsWith('0') && rawPhone.length == 11) {
      rawPhone = '91${rawPhone.substring(1)}';
    } else if (rawPhone.length == 10) {
      rawPhone = '91$rawPhone';
    }

    if (channel == 'whatsapp') {
      final waText =
          'GS HEALTH Referral Update\n\nHello ${req.patientName},\nYour consultation request for ${req.problemCategory} has been assigned to ${doctor.name} (${doctor.specialty}) at ${doctor.clinicName}.\nClinic: ${doctor.clinicAddress}\nContact: ${doctor.phone}';
      final waUrl = Uri.parse(rawPhone.isNotEmpty
          ? 'https://wa.me/$rawPhone?text=${Uri.encodeComponent(waText)}'
          : 'https://wa.me/?text=${Uri.encodeComponent(waText)}');
      try {
        await launchUrl(waUrl, mode: LaunchMode.externalApplication);
      } catch (_) {}
    } else if (channel == 'sms') {
      final smsText =
          'GS HEALTH: Hello ${req.patientName}, your medical consultation request for ${req.problemCategory} has been assigned to ${doctor.name} (${doctor.specialty}) at ${doctor.clinicName}. Phone: ${doctor.phone}';
      final smsUrl = Uri.parse(rawPhone.isNotEmpty
          ? 'sms:$rawPhone?body=${Uri.encodeComponent(smsText)}'
          : 'sms:?body=${Uri.encodeComponent(smsText)}');
      try {
        await launchUrl(smsUrl, mode: LaunchMode.externalApplication);
      } catch (_) {}
    }

    if (!dialogCtx.mounted) return;
    Navigator.of(dialogCtx).pop();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Doctor ${doctor.name} assigned successfully.'),
          backgroundColor: AppTheme.gsNavy,
        ),
      );
    }
  }

  Future<void> _handleLogout(BuildContext context) async {
    await SessionService().clearSession();
    _service.clearSubAdminSession();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Logged out of Coordinator workspace.'),
        duration: Duration(seconds: 2),
      ),
    );
    GoRouter.maybeOf(context)?.go('/login');
  }
}
