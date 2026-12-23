import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../../core/utils/appointment_whatsapp_helper.dart';
import '../../../../core/widgets/doctor_appointment_whatsapp_dialog.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../../core/widgets/denta_guru_logo.dart';
import '../../../../core/widgets/verification_status_banner.dart';
import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/firebase_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_back_navigation_handler.dart';
import '../../../../core/utils/clinic_directions_helper.dart';
import '../../../../core/utils/doctor_search_helper.dart';
import '../../../../core/utils/realtime_filter_helper.dart';
import '../../../../core/widgets/map_location_picker_dialog.dart';
import '../../../admin/presentation/widgets/doctor_slot_management_dialog.dart';
import '../../../patient/presentation/screens/doctor_profile_screen.dart';
import '../../../patient/presentation/widgets/referred_patients_sheet.dart';
import '../../../patient/presentation/widgets/share_app_section.dart';
import '../widgets/clinic_add_doctors_dialog.dart';
import '../widgets/gs_health_clinic_views.dart';
import 'clinic_favourite_clinics_screen.dart';
import 'clinic_favourite_doctors_screen.dart';
import 'clinic_profile_screen.dart';
import 'clinic_shared_records_screen.dart';
import '../widgets/clinic_refer_patient_sheet.dart';
import 'package:go_router/go_router.dart';

class ClinicDashboardScreen extends StatefulWidget {
  final String? clinicName;
  final int initialTab;
  final String? initialOpenSection;
  const ClinicDashboardScreen({
    super.key,
    this.clinicName,
    this.initialTab = 0,
    this.initialOpenSection,
  });

  @override
  State<ClinicDashboardScreen> createState() => _ClinicDashboardScreenState();
}

class _ClinicDashboardScreenState extends State<ClinicDashboardScreen> with WidgetsBindingObserver {
  int _currentIndex = 0;
  int _lastHandledNotificationTapSeq = 0;
  Timer? _realtimeDebounceTimer;
  final Set<String> _pendingRealtimeTables = <String>{};
  bool _realtimeDisconnected = false;
  String? _selectedClinicOverride;
  String _selectedDoctorDepartmentFilter = 'All';
  String _searchDoctorQuery = '';
  String _selectedAppointmentDoctor = 'All';
  String _selectedBookingStatusFilter = 'All';
  final Set<String> _processingBookingIds = {};
  final PatientProblemService _problemService = PatientProblemService();
  RealtimeChannel? _realtimeChannel;

  bool _isGenericPlaceholder(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower.isEmpty ||
        lower == 'patient' ||
        lower == 'clinic' ||
        lower == 'user' ||
        lower == 'doctor';
  }

  String get _currentClinicName {
    if (_selectedClinicOverride != null && !_isGenericPlaceholder(_selectedClinicOverride!)) {
      return _selectedClinicOverride!.trim();
    }
    if (widget.clinicName != null && !_isGenericPlaceholder(widget.clinicName!)) {
      return widget.clinicName!.trim();
    }
    final resolved = _problemService.resolveClinic();
    if (resolved != null && !_isGenericPlaceholder(resolved.clinicName)) {
      return resolved.clinicName.trim();
    }
    final session = SessionService().currentSession;
    final metaClinic = (session?.metadata['clinicName'] ?? session?.metadata['clinic_name'] ?? '').toString().trim();
    if (!_isGenericPlaceholder(metaClinic)) {
      return metaClinic;
    }
    final authName = _problemService.authenticatedClinicName.trim();
    if (!_isGenericPlaceholder(authName)) {
      return authName;
    }
    final sessionRole = session?.role.toLowerCase() ?? '';
    final sessionName = (session?.name ?? '').trim();
    if (!_isGenericPlaceholder(sessionName) && !sessionRole.contains('admin')) {
      return sessionName;
    }
    final allClinics = _problemService.allClinics;
    if (sessionRoleContainsAdmin(session?.role) && allClinics.isNotEmpty) {
      return allClinics.first.clinicName;
    }
    return '';
  }

  String get _scopedClinicName {
    if (_selectedClinicOverride != null && !_isGenericPlaceholder(_selectedClinicOverride!)) {
      return _selectedClinicOverride!.trim();
    }
    if (widget.clinicName != null && !_isGenericPlaceholder(widget.clinicName!)) {
      return widget.clinicName!.trim();
    }
    final resolved = _problemService.resolveClinic();
    if (resolved != null && !_isGenericPlaceholder(resolved.clinicName)) {
      return resolved.clinicName.trim();
    }
    final authName = _problemService.authenticatedClinicName.trim();
    if (!_isGenericPlaceholder(authName)) {
      return authName;
    }
    final session = SessionService().currentSession;
    if (session != null && session.role.toLowerCase().contains('clinic')) {
      final metaClinic = (session.metadata['clinicName'] ?? session.metadata['clinic_name'] ?? '').toString().trim();
      if (!_isGenericPlaceholder(metaClinic)) {
        return metaClinic;
      }
      final sessionName = (session.name ?? '').trim();
      if (!_isGenericPlaceholder(sessionName)) {
        return sessionName;
      }
    }
    if (sessionRoleContainsAdmin(session?.role) && _problemService.allClinics.isNotEmpty) {
      return _problemService.allClinics.first.clinicName.trim();
    }
    return '';
  }

  bool sessionRoleContainsAdmin(String? role) =>
      (role ?? '').toLowerCase().contains('admin');

  ClinicModel? get _resolvedClinic =>
      _problemService.resolveClinic(explicitClinicName: _scopedClinicName);

  String get _displayClinicName {
    final resolved = _resolvedClinic;
    if (resolved != null && !_isGenericPlaceholder(resolved.clinicName)) {
      return resolved.clinicName.trim();
    }
    final scoped = _scopedClinicName.trim();
    if (!_isGenericPlaceholder(scoped)) {
      return scoped;
    }
    return '';
  }

  List<DoctorModel> get _clinicDoctors {
    final resolved = _resolvedClinic;
    if (resolved != null) {
      return _problemService.getDoctorsForClinic(resolved);
    }
    final scoped = _displayClinicName;
    if (scoped.isEmpty) {
      if (_problemService.allClinics.isEmpty &&
          !_problemService.isAdminMode &&
          _problemService.authenticatedClinicName.isEmpty) {
        return _problemService.allDoctors
            .where((d) =>
                d.clinicName.trim().isNotEmpty &&
                d.clinicName.trim().toLowerCase() != 'independent practice')
            .toList();
      }
      return const [];
    }
    return _problemService.getClinicDoctors(scoped);
  }

  List<PatientConsultationRequest> get _clinicBookings {
    final scoped = _displayClinicName;
    if (scoped.isNotEmpty) {
      return _problemService.clinicBookingsFor(
        clinicId: _resolvedClinic?.id,
        clinicName: scoped,
      );
    }
    final docs = _clinicDoctors;
    if (docs.isEmpty) return const [];
    final docIds = <String>{
      for (final d in docs) ...[
        if (d.id.isNotEmpty) d.id,
        if (d.userId.isNotEmpty) d.userId,
      ]
    };
    final docNames = <String>{
      for (final d in docs)
        if (d.name.isNotEmpty) d.name.replaceAll('Dr.', '').trim().toLowerCase(),
    };
    final Map<String, PatientConsultationRequest> merged = {};
    for (final r in _problemService.requests) {
      merged[r.id] = r;
    }
    for (final r in _problemService.dentistAssignedRequests) {
      merged.putIfAbsent(r.id, () => r);
    }
    return merged.values.where((r) {
      final docId = (r.assignedDoctorId ?? r.preferredDoctorId ?? '').trim();
      final docName = (r.assignedDoctorName ?? r.preferredDoctorName ?? '')
          .replaceAll('Dr.', '')
          .trim()
          .toLowerCase();
      if (docId.isNotEmpty && docIds.contains(docId)) return true;
      if (docName.isNotEmpty &&
          docNames.any((n) => docName == n || docName.contains(n) || n.contains(docName))) {
        return true;
      }
      return false;
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentIndex = widget.initialTab >= 1 ? 1 : 0;
    if (widget.clinicName != null && widget.clinicName!.trim().isNotEmpty) {
      _selectedClinicOverride = widget.clinicName!.trim();
    }
    _problemService.addListener(_onServiceUpdate);
    _loadSavedProcedurePrices();
    // Single deduplicated startup sync (avoids 3 duplicate pre-sync calls)
    _problemService.syncAllDataFromApi();

    // Fallback polling (90s, lightweight operational feeds only) — paused when inactive or while Realtime is connected
    _fallbackSyncTimer = Timer.periodic(const Duration(seconds: 90), (_) async {
      if (!mounted || !_isAppActive || _clinicRealtimeConnected || _isBackgroundSyncing) return;
      if (SessionService().currentSession == null) return;
      await _syncClinicOperationalFeedsQuietly();
    });

    // Debounced Supabase Realtime listener for live bookings, referrals, shared records, doctors, clinics & notifications
    unawaited(_initClinicRealtime());

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (FirebaseService.consumePendingNotificationNavigation()) return;
      _applyClinicOpenSection(widget.initialOpenSection);
    });
    FirebaseService.notificationTapEvents
        .addListener(_onClinicNotificationTapEvent);
  }

  @override
  void didUpdateWidget(covariant ClinicDashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      setState(() => _currentIndex = widget.initialTab >= 1 ? 1 : 0);
    }
    if (widget.initialOpenSection != oldWidget.initialOpenSection) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyClinicOpenSection(widget.initialOpenSection);
      });
    }
  }

  void _onClinicNotificationTapEvent() {
    final ev = FirebaseService.notificationTapEvents.value;
    if (!mounted || ev == null) return;
    final seq = (ev['_tapSeq'] as int?) ?? 0;
    if (seq <= _lastHandledNotificationTapSeq) return;
    final targetRoute = (ev['_targetRoute'] ?? '').toString();
    if (!targetRoute.startsWith('/clinic')) return;
    _lastHandledNotificationTapSeq = seq;
    final uri = Uri.tryParse(targetRoute);
    if (uri == null) return;
    final nextTab = int.tryParse(uri.queryParameters['tab'] ?? '') ?? 0;
    final section = uri.queryParameters['openSection'];
    if (mounted) {
      setState(() => _currentIndex = nextTab >= 1 ? 1 : 0);
    }
    if (section != null && section.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyClinicOpenSection(section);
      });
    }
  }

  String? _lastAppliedOpenSection;
  DateTime? _lastAppliedOpenSectionAt;

  void _applyClinicOpenSection(String? rawSection) {
    final section = (rawSection ?? '').trim().toLowerCase();
    if (section.isEmpty || !mounted) return;
    final now = DateTime.now();
    if (_lastAppliedOpenSection == section &&
        _lastAppliedOpenSectionAt != null &&
        now.difference(_lastAppliedOpenSectionAt!) < const Duration(milliseconds: 1500)) {
      return;
    }
    _lastAppliedOpenSection = section;
    _lastAppliedOpenSectionAt = now;
    final clinic = _problemService.resolveClinic();
    final clinicId = (clinic?.id ?? _problemService.authenticatedClinicId).trim();
    final clinicName = (clinic?.clinicName ??
            _selectedClinicOverride ??
            _problemService.authenticatedClinicName)
        .trim();
    if (section == 'shared_records') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ClinicSharedRecordsScreen(
            clinicName: clinicName,
            clinicId: clinicId,
          ),
        ),
      );
    } else if (section == 'notifications') {
      _problemService.syncNotificationsFromApi(role: 'Clinic');
      showClinicNotificationsSheet(
        context: context,
        notifications: _problemService.getNotificationsForRole(
          'Clinic',
          clinicId: clinicId,
          clinicName: clinicName,
        ),
        listenable: _problemService,
        notificationsBuilder: () => _problemService.getNotificationsForRole(
          'Clinic',
          clinicId: clinicId,
          clinicName: clinicName,
        ),
        onMarkRead: (id) async {
          await _problemService.markNotificationRead(id);
          if (mounted) setState(() {});
        },
        onMarkAllRead: () async {
          await _problemService.markAllNotificationsRead(
            'Clinic',
            clinicId: clinicId,
            clinicName: clinicName,
          );
          if (mounted) setState(() {});
        },
        onTapNotification: (notif) {
          final text = '${notif.title} ${notif.message}'.toLowerCase();
          if (text.contains('referral')) {
            if (mounted) setState(() => _currentIndex = 1);
          } else {
            if (mounted) setState(() => _currentIndex = 0);
          }
        },
      );
    } else if (section == 'appointments') {
      if (mounted) setState(() => _currentIndex = 0);
    }
  }

  Timer? _fallbackSyncTimer;
  bool _isAppActive = true;
  bool _clinicRealtimeConnected = false;
  bool _isBackgroundSyncing = false;
  String? _boundRealtimeClinicId;
  bool _realtimeInitInFlight = false;

  Future<void> _syncClinicOperationalFeedsQuietly() async {
    if (!mounted || _isBackgroundSyncing) return;
    _isBackgroundSyncing = true;
    try {
      await Future.wait([
        _problemService.syncAppointmentsFromApi(),
        _problemService.syncClinicReferralsFromApi(),
        _problemService.syncNotificationsFromApi(role: 'Clinic'),
      ]);
    } finally {
      _isBackgroundSyncing = false;
    }
  }

  Future<void> _disposeClinicRealtimeChannel() async {
    final existing = _realtimeChannel;
    _realtimeChannel = null;
    if (existing != null) {
      try {
        await SupabaseService.safeClient?.removeChannel(existing);
      } catch (_) {}
    }
    _clinicRealtimeConnected = false;
  }

  Future<void> _initClinicRealtime({bool forceRebind = false}) async {
    if (_realtimeInitInFlight) return;
    final sess = SessionService().currentSession;
    final resolvedClinic = _problemService.resolveClinic();
    final resolvedClinicId = (resolvedClinic != null && resolvedClinic.id.trim().isNotEmpty)
        ? resolvedClinic.id.trim()
        : (_problemService.authenticatedClinicId.trim().isNotEmpty
            ? _problemService.authenticatedClinicId.trim()
            : (sess?.metadata['clinicId']?.toString() ?? '').trim());
    final sessionUserId = (sess?.userId ?? '').trim();
    final hasValidClinicUuid = RealtimeFilterHelper.isValidUuid(resolvedClinicId);

    if (!forceRebind && _realtimeChannel != null) {
      // L-1: Rebind once clinic entity ID finishes hydrating if initially unavailable
      if (hasValidClinicUuid && _boundRealtimeClinicId != resolvedClinicId) {
        await _initClinicRealtime(forceRebind: true);
      }
      return;
    }

    _realtimeInitInFlight = true;
    try {
      if (forceRebind) {
        await _disposeClinicRealtimeChannel();
      }
      try {
        await SessionService().bindRealtimeSession();
      } catch (_) {}
      if (!mounted || _realtimeChannel != null) return;
      final sbClient = SupabaseService.safeClient;
      if (sbClient != null) {
        final recipientIds = RealtimeFilterHelper.buildClinicNotificationRecipients(
          clinicId: hasValidClinicUuid ? resolvedClinicId : null,
          userId: RealtimeFilterHelper.isValidUuid(sessionUserId) ? sessionUserId : null,
        );
        final notifFilter = RealtimeFilterHelper.buildRecipientIdFilter(recipientIds);
        _boundRealtimeClinicId = hasValidClinicUuid ? resolvedClinicId : null;

        _realtimeChannel = sbClient
            .channel('clinic_dashboard_${DateTime.now().millisecondsSinceEpoch}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'appointments',
              filter: hasValidClinicUuid
                  ? PostgresChangeFilter(
                      type: PostgresChangeFilterType.eq,
                      column: 'clinic_id',
                      value: resolvedClinicId,
                    )
                  : null,
              callback: (_) => _scheduleClinicRealtimeRefresh('appointments'),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'referrals',
              callback: (_) => _scheduleClinicRealtimeRefresh('referrals'),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'medical_records',
              callback: (_) => _scheduleClinicRealtimeRefresh('medical_records'),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'notifications',
              filter: notifFilter,
              callback: (_) => _scheduleClinicRealtimeRefresh('notifications'),
            )
            .subscribe((status, err) {
              if (status == RealtimeSubscribeStatus.channelError ||
                  status == RealtimeSubscribeStatus.timedOut ||
                  status == RealtimeSubscribeStatus.closed) {
                _clinicRealtimeConnected = false;
                _realtimeDisconnected = true;
                debugPrint('⚠️ Clinic Realtime status: $status ($err)');
              } else if (status == RealtimeSubscribeStatus.subscribed) {
                final wasDisconnected = _realtimeDisconnected;
                _clinicRealtimeConnected = true;
                _realtimeDisconnected = false;
                if (wasDisconnected && mounted) {
                  // Targeted operational recovery on reconnect (avoids full-DB sync storm)
                  unawaited(_syncClinicOperationalFeedsQuietly());
                }
              }
            });
      }
    } catch (e) {
      debugPrint('Clinic Realtime Channel Notice: $e');
    } finally {
      _realtimeInitInFlight = false;
    }
  }

  void _scheduleClinicRealtimeRefresh(String table) {
    if (!mounted) return;
    _pendingRealtimeTables.add(table);
    _realtimeDebounceTimer?.cancel();
    _realtimeDebounceTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      final tables = Set<String>.from(_pendingRealtimeTables);
      _pendingRealtimeTables.clear();
      if (tables.contains('appointments')) {
        _problemService.syncAppointmentsFromApi();
      }
      if (tables.contains('referrals')) {
        _problemService.syncClinicReferralsFromApi();
      }
      if (tables.contains('medical_records')) {
        _problemService.syncClinicSharedRecordsFromApi();
      }
      if (tables.contains('dentists')) {
        _problemService.syncDoctorsFromApi();
      }
      if (tables.contains('clinics')) {
        _problemService.syncClinicsFromApi();
      }
      if (tables.contains('notifications') || tables.isNotEmpty) {
        _problemService.syncNotificationsFromApi(role: 'Clinic');
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppActive = true;
      if (mounted) {
        unawaited(_syncClinicOperationalFeedsQuietly());
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isAppActive = false;
    }
  }

  Future<void> _loadSavedProcedurePrices() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('dentaguru_clinic_procedure_prices');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map && mounted) {
          setState(() {
            decoded.forEach((k, v) {
              _procedurePrices[k.toString()] = v.toString();
            });
          });
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    FirebaseService.notificationTapEvents
        .removeListener(_onClinicNotificationTapEvent);
    WidgetsBinding.instance.removeObserver(this);
    _fallbackSyncTimer?.cancel();
    _realtimeDebounceTimer?.cancel();
    _problemService.removeListener(_onServiceUpdate);
    if (_realtimeChannel != null) {
      try {
        SupabaseService.safeClient?.removeChannel(_realtimeChannel!);
      } catch (_) {}
      _realtimeChannel = null;
    }
    super.dispose();
  }

  void _onServiceUpdate() {
    final hydratedClinicId = (_problemService.resolveClinic()?.id ?? _problemService.authenticatedClinicId).trim();
    if (RealtimeFilterHelper.isValidUuid(hydratedClinicId) &&
        _boundRealtimeClinicId != hydratedClinicId &&
        !_realtimeInitInFlight) {
      unawaited(_initClinicRealtime(forceRebind: true));
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return RootBackNavigationScope(
      onBackPressed: () {
        if (_currentIndex != 0) {
          setState(() => _currentIndex = 0);
          return true;
        }
        return false;
      },
      child: _buildGsHealthClinicScaffold(context),
    );
  }

  Widget _buildGsHealthClinicScaffold(BuildContext context) {
    final clinic = _resolvedClinic;
    final clinicName = _displayClinicName;
    final clinicId = clinic?.id ?? _problemService.authenticatedClinicId;
    final clinicLocation = (clinic?.location.trim().isNotEmpty == true)
        ? clinic!.location.trim()
        : _problemService.authenticatedClinicLocation.trim();
    final coverUrl = _problemService.clinicCoverUrlFor(
      clinicId,
      clinicName,
      fallbackUrl: clinic?.coverImageUrl ?? '',
    );
    final coverBytes = _problemService.clinicCoverBytesFor(clinicId, clinicName);
    final isFeatured = _problemService.isClinicFeaturedFor(
      clinicId,
      clinicName,
      modelValue: clinic?.isFeatured ?? false,
    );
    final featuredPlan = _problemService.clinicFeaturedPlanFor(
      clinicId,
      clinicName,
      modelValue: clinic?.featuredPlan ?? '',
    );

    final attachedDoctors = _clinicDoctors;
    final bookings = _clinicBookings;
    final overlappingIds = _computeOverlappingBookingIds(bookings);
    final now = DateTime.now();

    final statusCounts = GsHealthClinicBookingsView.computeStatusCounts(bookings);
    int visitsTodayCount = 0;
    final int awaitingCount = statusCounts['Pending'] ?? 0;
    final int completedCount = statusCounts['Completed'] ?? 0;
    for (final b in bookings) {
      final cat = GsHealthClinicBookingsView.normalizeCategory(b.status);
      if (cat == 'Cancelled' || cat == 'Rejected' || cat == 'No Show') continue;
      final rawDate = (b.confirmedDate ?? '').trim();
      DateTime? parsed;
      if (rawDate.isNotEmpty) {
        final tryIso = DateTime.tryParse(rawDate);
        if (tryIso != null) {
          parsed = tryIso.isUtc ? tryIso.toLocal() : tryIso;
        } else {
          final dmy = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$').firstMatch(rawDate);
          if (dmy != null) {
            final d = int.tryParse(dmy.group(1) ?? '');
            final m = int.tryParse(dmy.group(2) ?? '');
            final y = int.tryParse(dmy.group(3) ?? '');
            if (d != null && m != null && y != null) {
              parsed = DateTime(y, m, d);
            }
          }
        }
      }
      if (parsed != null &&
          parsed.year == now.year &&
          parsed.month == now.month &&
          parsed.day == now.day) {
        visitsTodayCount++;
      }
    }

    final referrals = _problemService.clinicReferralsFor(clinicName: clinicName, clinicId: clinicId);
    final notifications = _problemService.getNotificationsForRole(
      'Clinic',
      clinicId: clinicId,
      clinicName: clinicName,
    );
    final unreadCount = notifications.where((n) => !n.isRead).length;

    Future<void> refreshAll() async {
      await Future.wait([
        _problemService.syncClinicsFromApi(),
        _problemService.syncDoctorsFromApi(),
        if (clinic != null) _problemService.fetchClinicDoctors(clinic),
        _problemService.syncAppointmentsFromApi(),
        _problemService.syncProblemRequestsFromApi(),
        _problemService.syncClinicReferralsFromApi(clinicId: clinicId, clinicName: clinicName),
        _problemService.syncClinicFavouriteDoctorsFromApi(),
        _problemService.syncClinicFavouriteClinicsFromApi(),
        _problemService.syncClinicSharedRecordsFromApi(clinicId: clinicId),
        _problemService.syncAdminReferralsFromApi(),
        _problemService.syncNotificationsFromApi(role: 'Clinic'),
      ]);
    }

    void openReferPatientSheet({
      String initialDestinationMode = 'clinic',
      Map<String, dynamic>? initialSelectedDoctor,
      Map<String, dynamic>? initialSelectedClinic,
    }) {
      ClinicReferPatientSheet.show(
        context,
        clinicId: clinicId,
        clinicName: clinicName,
        clinicPhone: clinic?.phone ?? _problemService.authenticatedClinicPhone,
        clinicAddress: clinicLocation,
        initialDestinationMode: initialDestinationMode,
        initialSelectedDoctor: initialSelectedDoctor,
        initialSelectedClinic: initialSelectedClinic,
        onReferralSubmitted: () {
          _problemService.syncClinicReferralsFromApi(clinicId: clinicId, clinicName: clinicName);
          if (mounted) setState(() {});
        },
      );
    }

    void openReferralsSheet() {
      showClinicReferralsSheet(
        context: context,
        clinicName: clinicName,
        clinicId: clinicId,
        referrals: _problemService.clinicReferralsFor(clinicName: clinicName, clinicId: clinicId),
        onOpenReferralDirectory: () => ReferredPatientsSheet.show(context),
        onReferPatient: openReferPatientSheet,
        onAcceptReferral: (refId) => _problemService.acceptPatientReferralByDoctor(refId),
        onRejectReferral: (refId) => _problemService.rejectPatientReferralByDoctor(
          refId,
          rejectionReason: 'Declined by clinic',
        ),
      );
    }

    void openNotifications() {
      _problemService.syncNotificationsFromApi(role: 'Clinic');
      showClinicNotificationsSheet(
        context: context,
        notifications: notifications,
        listenable: _problemService,
        notificationsBuilder: () => _problemService.getNotificationsForRole(
          'Clinic',
          clinicId: clinicId,
          clinicName: clinicName,
        ),
        onMarkRead: (id) async {
          final ok = await _problemService.markNotificationRead(id);
          if (!mounted) return;
          if (!ok) {
            ScaffoldMessenger.of(this.context).showSnackBar(
              const SnackBar(
                content: Text('Could not mark notification as read. Please retry.'),
                backgroundColor: AppTheme.gsRed,
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          setState(() {});
        },
        onMarkAllRead: () async {
          final ok = await _problemService.markAllNotificationsRead(
            'Clinic',
            clinicId: clinicId,
            clinicName: clinicName,
          );
          if (!mounted) return;
          if (!ok) {
            ScaffoldMessenger.of(this.context).showSnackBar(
              const SnackBar(
                content: Text('Could not mark all notifications as read. Please retry.'),
                backgroundColor: AppTheme.gsRed,
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          setState(() {});
        },
        onTapNotification: (notif) {
          final lower = '${notif.title} ${notif.message}'.toLowerCase();
          if (lower.contains('referral')) {
            openReferralsSheet();
          } else if (lower.contains('booking') || lower.contains('appointment') || lower.contains('visit')) {
            setState(() {
              _selectedBookingStatusFilter = 'All';
              _currentIndex = 1;
            });
          }
        },
      );
    }

    void openEditDetails() {
      final sessionMeta = SessionService().currentSession?.metadata ?? const <String, dynamic>{};
      final metaDeptIds = (sessionMeta['departmentIds'] is List)
          ? (sessionMeta['departmentIds'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
          : const <String>[];
      final metaDepts = (sessionMeta['departments'] is List)
          ? (sessionMeta['departments'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
          : const <String>[];
      final initDeptIds = (clinic?.departmentIds.isNotEmpty == true)
          ? clinic!.departmentIds
          : metaDeptIds;
      final initDeptNames = (clinic?.services.isNotEmpty == true)
          ? clinic!.services
          : metaDepts;

      final initCity = (clinic?.city.trim().isNotEmpty == true)
          ? clinic!.city.trim()
          : (sessionMeta['city'] ?? '').toString().trim();
      final initDistrict = (clinic?.district.trim().isNotEmpty == true)
          ? clinic!.district.trim()
          : (sessionMeta['district'] ?? '').toString().trim();
      final initState = (clinic?.state.trim().isNotEmpty == true)
          ? clinic!.state.trim()
          : (sessionMeta['state'] ?? '').toString().trim();
      final initPincode = (clinic?.pincode.trim().isNotEmpty == true)
          ? clinic!.pincode.trim()
          : (sessionMeta['pincode'] ?? '').toString().trim();
      final initCountry = (clinic?.country.trim().isNotEmpty == true)
          ? clinic!.country.trim()
          : ((sessionMeta['country'] ?? 'India').toString().trim().isNotEmpty
              ? (sessionMeta['country'] ?? 'India').toString().trim()
              : 'India');
      final initPlaceId = (clinic?.placeId.trim().isNotEmpty == true)
          ? clinic!.placeId.trim()
          : (sessionMeta['placeId'] ?? sessionMeta['place_id'] ?? '').toString().trim();
      final double? initLat = clinic?.latitude ?? double.tryParse((sessionMeta['latitude'] ?? '').toString());
      final double? initLng = clinic?.longitude ?? double.tryParse((sessionMeta['longitude'] ?? '').toString());

      showEditClinicDetailsSheet(
        context: context,
        clinicId: clinicId,
        initialName: clinicName,
        initialLocation: clinicLocation,
        initialCity: initCity,
        initialDistrict: initDistrict,
        initialState: initState,
        initialPincode: initPincode,
        initialCountry: initCountry,
        initialLatitude: initLat,
        initialLongitude: initLng,
        initialPlaceId: initPlaceId,
        initialCoverUrl: coverUrl,
        initialCoverBytes: coverBytes,
        availableDepartments: _problemService.activeSpecialties,
        initialDepartmentIds: initDeptIds,
        initialDepartmentNames: initDeptNames,
        onSave: ({
          required String name,
          required String location,
          required String coverUrl,
          Uint8List? coverBytes,
          bool removeCoverPhoto = false,
          List<String> departmentIds = const [],
          List<String> departmentNames = const [],
        }) async {
          final res = await _problemService.updateClinicDetails(
            clinicId: clinicId,
            clinicName: name,
            location: location,
            previousClinicName: clinicName,
            coverImageUrl: removeCoverPhoto ? '' : coverUrl,
            coverImageBytes: removeCoverPhoto ? null : coverBytes,
            removeCoverPhoto: removeCoverPhoto,
            departmentIds: departmentIds,
            departments: departmentNames,
          );
          if (res['success'] != true && mounted) {
            ScaffoldMessenger.of(this.context).showSnackBar(
              SnackBar(
                content: Text((res['message'] ?? 'Failed to save clinic details.').toString()),
                backgroundColor: const Color(0xFFFE3434),
              ),
            );
          }
        },
        onSaveWithLocation: ({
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
          bool removeCoverPhoto = false,
          List<String> departmentIds = const [],
          List<String> departmentNames = const [],
        }) async {
          final res = await _problemService.updateClinicDetails(
            clinicId: clinicId,
            clinicName: name,
            location: location,
            city: city,
            district: district,
            state: state,
            pincode: pincode,
            country: country,
            latitude: latitude,
            longitude: longitude,
            placeId: placeId,
            clearLocation: ClinicDirectionsHelper.isGoogleMapsUrl(placeId) &&
                (latitude == null || longitude == null),
            previousClinicName: clinicName,
            coverImageUrl: removeCoverPhoto ? '' : coverUrl,
            coverImageBytes: removeCoverPhoto ? null : coverBytes,
            removeCoverPhoto: removeCoverPhoto,
            departmentIds: departmentIds,
            departments: departmentNames,
          );
          if (res['success'] != true) {
            if (mounted) {
              ScaffoldMessenger.of(this.context).showSnackBar(
                SnackBar(
                  content: Text((res['message'] ?? 'Failed to save clinic details.').toString()),
                  backgroundColor: const Color(0xFFFE3434),
                ),
              );
            }
            return;
          }
          if (SessionService().currentSession?.role.toLowerCase().contains('clinic') == true) {
            await SessionService().updateSessionUser(
              name: name,
              additionalMetadata: {
                'clinicName': name,
                'clinic_name': name,
                'clinicAddress': location,
                'location': location,
                'city': city,
                'district': district,
                'state': state,
                'pincode': pincode,
                'country': country,
                if (latitude != null) 'latitude': latitude else if (ClinicDirectionsHelper.isGoogleMapsUrl(placeId)) 'latitude': null,
                if (longitude != null) 'longitude': longitude else if (ClinicDirectionsHelper.isGoogleMapsUrl(placeId)) 'longitude': null,
                'placeId': placeId,
                'coverImageUrl': removeCoverPhoto ? '' : coverUrl,
                'departmentIds': departmentIds,
                'departments': departmentNames,
              },
            );
          }
          if (!mounted) return;
          setState(() => _selectedClinicOverride = name);
          ScaffoldMessenger.of(this.context).showSnackBar(
            const SnackBar(
              content: Text('Clinic details & location saved.'),
              backgroundColor: AppTheme.gsNavy,
            ),
          );
        },
      );
    }

    void openFeaturedPlan() {
      showFeaturedClinicPlanSheet(
        context: context,
        currentIsFeatured: isFeatured,
        currentPlan: featuredPlan,
        onUpdatePlan: (featured, plan) async {
          final res = await _problemService.updateClinicDetails(
            clinicId: clinicId,
            clinicName: clinicName.isNotEmpty ? clinicName : 'Clinic Workspace',
            location: clinicLocation,
            previousClinicName: clinicName,
            isFeatured: featured,
            featuredPlan: plan,
          );
          if (mounted) {
            final ok = res['success'] == true;
            ScaffoldMessenger.of(this.context).showSnackBar(
              SnackBar(
                content: Text(
                  ok
                      ? (featured
                          ? 'Featured clinic plan active ($plan).'
                          : 'Featured clinic plan paused.')
                      : (res['message'] ?? 'Failed to update featured clinic plan.').toString(),
                ),
                backgroundColor: ok ? AppTheme.gsNavy : const Color(0xFFFE3434),
              ),
            );
          }
        },
      );
    }

    void openProfile() {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ClinicProfileScreen()),
      );
    }

    final List<String> missingClinicProfileFields = <String>[
      if (clinicName.trim().isEmpty || clinicName.trim().toLowerCase() == 'clinic') 'Clinic Name',
      if (clinicLocation.trim().isEmpty) 'Clinic Address',
      if ((clinic?.services ?? const <String>[]).isEmpty &&
          (SessionService().currentSession?.metadata['departments'] is! List ||
              (SessionService().currentSession?.metadata['departments'] as List).isEmpty))
        'Departments / Services',
    ];

    Widget? combinedTopBanner;
    final Widget? incompleteProfileBanner = missingClinicProfileFields.isNotEmpty
        ? Container(
            key: const Key('clinic_incomplete_profile_banner'),
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline_rounded, color: Color(0xFFB45309), size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Complete Your Existing Clinic Profile',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF92400E),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Missing details: ${missingClinicProfileFields.join(', ')}. Update your existing clinic record below.',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF78350F)),
                      ),
                      const SizedBox(height: 8),
                      ElevatedButton.icon(
                        key: const Key('clinic_complete_existing_profile_btn'),
                        onPressed: openEditDetails,
                        icon: const Icon(Icons.edit_outlined, size: 15),
                        label: const Text('Complete Existing Profile', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.gsNavy,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        : null;

    if (clinicId.isNotEmpty || incompleteProfileBanner != null) {
      combinedTopBanner = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (incompleteProfileBanner != null) incompleteProfileBanner,
          if (clinicId.isNotEmpty)
            VerificationStatusBanner(
              entityType: 'clinic',
              entityId: clinicId,
              onStatusUpdated: () => _problemService.syncClinicsFromApi(),
            ),
        ],
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _currentIndex,
          children: [
            GsHealthClinicOverview(
              clinicName: clinicName,
              clinicLocation: clinicLocation,
              coverImageUrl: coverUrl,
              coverImageBytes: coverBytes,
              verificationBanner: combinedTopBanner,
              isFeatured: isFeatured,
              featuredPlan: featuredPlan,
              unreadNotifications: unreadCount,
              referralsCount: referrals.length,
              favouriteDoctorsCount: _problemService.clinicFavouriteDoctors.length,
              favouriteClinicsCount: _problemService.clinicFavouriteClinics.length,
              sharedRecordsCount: _problemService.clinicSharedRecords.length,
              recentReferrals: referrals,
              onReferPatient: openReferPatientSheet,
              onOpenFavouriteDoctors: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ClinicFavouriteDoctorsScreen(
                      onReferPatientToDoctor: (doc) {
                        Navigator.of(context).pop();
                        openReferPatientSheet(
                          initialDestinationMode: 'doctor',
                          initialSelectedDoctor: {
                            'id': doc.id,
                            'userId': doc.userId,
                            'name': doc.name,
                            'specialty': doc.specialty,
                            'qualification': doc.qualification,
                            'clinicId': doc.clinicId,
                            'clinicName': doc.clinicName,
                            'city': doc.city,
                            'pincode': doc.pincode,
                            'clinicAddress': doc.clinicAddress,
                            'isApproved': doc.isPubliclyEligible,
                            'verificationStatus': doc.verificationStatus,
                            'isAvailable': doc.isAvailable,
                            'isDeleted': doc.isDeleted,
                            'accountStatus': doc.accountStatus,
                            'associatedClinics': doc.associatedClinics,
                          },
                        );
                      },
                    ),
                  ),
                );
              },
              onOpenFavouriteClinics: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ClinicFavouriteClinicsScreen(
                      onReferPatientToClinic: (selectedClinic) {
                        Navigator.of(context).pop();
                        openReferPatientSheet(
                          initialDestinationMode: 'doctor',
                          initialSelectedClinic: {
                            'id': selectedClinic.id,
                            'clinicId': selectedClinic.id,
                            'clinicName': selectedClinic.clinicName,
                            'clinicAddress': selectedClinic.displayAddress,
                            'location': selectedClinic.location,
                            'city': selectedClinic.city,
                            'pincode': selectedClinic.pincode,
                            'phone': selectedClinic.phone,
                          },
                        );
                      },
                    ),
                  ),
                );
              },
              onOpenSharedRecords: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ClinicSharedRecordsScreen(
                      clinicName: clinicName,
                      clinicId: clinicId,
                    ),
                  ),
                );
              },
              visitsTodayCount: visitsTodayCount,
              awaitingConfirmationCount: awaitingCount,
              completedVisitsCount: completedCount,
              attachedDoctors: attachedDoctors,
              recentAppointments: bookings,
              onNotifications: openNotifications,
              onProfile: openProfile,
              onEditDetails: openEditDetails,
              onOpenFeaturedPlan: openFeaturedPlan,
              onOpenReferrals: openReferralsSheet,
              onOpenAdvertise: () => showAdvertiseOnGsHealthSheet(
                context: context,
                clinicName: clinicName,
                onSubmit: ({
                  required String headline,
                  required String audience,
                  required String notes,
                }) async {
                  final res = await _problemService.submitClinicAdRequest(
                    clinicName: clinicName,
                    headline: headline,
                    targetAudience: audience,
                    notes: notes,
                  );
                  if (context.mounted) {
                    final ok = res['success'] == true;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? 'Sponsored banner request submitted to GS HEALTH.'
                              : (res['message']?.toString() ?? 'Failed to submit sponsored banner request.'),
                        ),
                        backgroundColor: ok ? AppTheme.gsNavy : Colors.red.shade700,
                      ),
                    );
                  }
                },
              ),
              onTapBookingsStat: (filter) {
                setState(() {
                  _selectedBookingStatusFilter = filter;
                  _currentIndex = 2;
                });
              },
              onViewAllAppointments: () {
                setState(() {
                  _selectedBookingStatusFilter = 'All';
                  _currentIndex = 2;
                });
              },
              onViewAllDoctors: () {
                setState(() => _currentIndex = 1);
              },
              onViewAllPatientActivity: () {
                setState(() {
                  _selectedBookingStatusFilter = 'All';
                  _currentIndex = 2;
                });
              },
              onAddDoctor: () => _openAssociateExistingDoctorsDialog(
                context,
                clinic: clinic,
                clinicId: clinicId,
                clinicName: clinicName,
                attachedDoctors: attachedDoctors,
                onRefresh: refreshAll,
              ),
              onRefresh: refreshAll,
              onToggleDoctorStatus: _toggleClinicDoctorStatus,
              onViewDoctorProfile: _openClinicDoctorProfile,
              onEditDoctor: (doc) => _showEditClinicDoctorDialog(context, doc),
              onManageDoctorSlots: (doc) =>
                  DoctorSlotManagementDialog.show(context, initialDoctor: doc),
              onRemoveDoctor: (doc) => _confirmRemoveDoctorFromClinic(context, doc),
            ),
            _buildClinicDoctorsTab(
              context,
              clinic: clinic,
              clinicId: clinicId,
              clinicName: clinicName,
              clinicLocation: clinicLocation,
              attachedDoctors: attachedDoctors,
              onAddDoctors: () => _openAssociateExistingDoctorsDialog(
                context,
                clinic: clinic,
                clinicId: clinicId,
                clinicName: clinicName,
                attachedDoctors: attachedDoctors,
                onRefresh: refreshAll,
              ),
              onRegisterNewDoctor: () => _openAssociateExistingDoctorsDialog(
                context,
                clinic: clinic,
                clinicId: clinicId,
                clinicName: clinicName,
                attachedDoctors: attachedDoctors,
                onRefresh: refreshAll,
                initialRegisterNew: true,
              ),
              onRefresh: refreshAll,
            ),
            GsHealthClinicBookingsView(
              allBookings: bookings,
              clinicName: clinicName,
              selectedFilter: _selectedBookingStatusFilter,
              processingBookingIds: _processingBookingIds,
              overlappingBookingIds: overlappingIds,
              onSelectFilter: (filter) =>
                  setState(() => _selectedBookingStatusFilter = filter),
              onConfirmBooking: _handleConfirmBooking,
              onCancelBooking: _handleCancelBookingWithDialog,
              onRefresh: refreshAll,
            ),
            _buildClinicProfileTab(
              context,
              clinic: clinic,
              clinicId: clinicId,
              clinicName: clinicName,
              clinicLocation: clinicLocation,
              coverImageUrl: coverUrl,
              coverImageBytes: coverBytes,
              attachedDoctorsCount: attachedDoctors.length,
              totalAppointmentsCount: bookings.length,
              pendingAppointmentsCount: awaitingCount,
              completedAppointmentsCount: completedCount,
              statusCounts: statusCounts,
              onEditDetails: openEditDetails,
              onOpenFullProfile: openProfile,
              onReferPatient: openReferPatientSheet,
              onRefresh: refreshAll,
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: BottomNavigationBar(
            currentIndex: _currentIndex.clamp(0, 3),
            type: BottomNavigationBarType.fixed,
            backgroundColor: Colors.white,
            elevation: 0,
            selectedItemColor: AppTheme.gsNavy,
            unselectedItemColor: AppTheme.textMuted,
            selectedLabelStyle: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
            ),
            unselectedLabelStyle: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
            onTap: (index) => setState(() => _currentIndex = index),
            items: const [
              BottomNavigationBarItem(
                icon: Icon(Icons.apartment_outlined),
                activeIcon: Icon(Icons.apartment_rounded, color: AppTheme.gsNavy),
                label: 'Overview',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.medical_services_outlined),
                activeIcon: Icon(Icons.medical_services_rounded, color: AppTheme.gsNavy),
                label: 'Doctors',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.calendar_today_outlined),
                activeIcon: Icon(Icons.calendar_today_rounded, color: AppTheme.gsRed),
                label: 'Appointments',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.store_mall_directory_outlined),
                activeIcon: Icon(Icons.store_mall_directory_rounded, color: AppTheme.gsNavy),
                label: 'Profile',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAssociateExistingDoctorsDialog(
    BuildContext context, {
    ClinicModel? clinic,
    required String clinicId,
    required String clinicName,
    required List<DoctorModel> attachedDoctors,
    required Future<void> Function() onRefresh,
    bool initialRegisterNew = false,
  }) async {
    final assocIds = <String>{
      for (final d in attachedDoctors) ...[
        if (d.id.trim().isNotEmpty) d.id.trim(),
        if (d.userId.trim().isNotEmpty) d.userId.trim(),
      ],
    };
    await ClinicAddDoctorsDialog.show(
      context,
      clinicId: clinicId.isNotEmpty ? clinicId : 'default',
      clinicName: clinicName.isNotEmpty ? clinicName : 'Clinic',
      clinic: clinic,
      allRegisteredDoctors: _problemService.allDoctors,
      alreadyAssociatedDoctorIds: assocIds,
      initialRegisterNew: initialRegisterNew,
      onDoctorsAssociated: () {
        onRefresh();
      },
    );
  }

  Widget _buildClinicDoctorsTab(
    BuildContext context, {
    required ClinicModel? clinic,
    required String clinicId,
    required String clinicName,
    required String clinicLocation,
    required List<DoctorModel> attachedDoctors,
    required VoidCallback onAddDoctors,
    required VoidCallback onRegisterNewDoctor,
    required Future<void> Function() onRefresh,
  }) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Associated Doctors (${attachedDoctors.length})',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    clinicName.isNotEmpty ? clinicName : 'Clinic Directory',
                    style: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('clinic_dashboard_register_new_doctor_btn'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      side: const BorderSide(color: AppTheme.gsNavy),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: onRegisterNewDoctor,
                    icon: const Icon(Icons.person_add_alt_rounded, size: 18),
                    label: const Text('Register New Doctor'),
                  ),
                  ElevatedButton.icon(
                    key: const Key('clinic_dashboard_add_doctors_btn'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: onAddDoctors,
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: const Text('Add Doctors'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (attachedDoctors.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Column(
                children: [
                  Icon(Icons.medical_services_outlined, size: 42, color: AppTheme.textMuted),
                  SizedBox(height: 10),
                  Text('No Doctors Associated Yet', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  SizedBox(height: 4),
                  Text(
                    'Tap "Add Doctors" to search and associate existing registered doctors with your clinic.',
                    style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else
            ...attachedDoctors.map((doc) {
              final hasBytes = doc.photoBytes != null && doc.photoBytes!.isNotEmpty;
              final hasUrl = (doc.profileImageUrl ?? '').trim().isNotEmpty;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.1),
                      backgroundImage: hasBytes
                          ? MemoryImage(doc.photoBytes!)
                          : (hasUrl ? NetworkImage(doc.profileImageUrl!) as ImageProvider : null),
                      child: (!hasBytes && !hasUrl)
                          ? const Icon(Icons.person_rounded, color: AppTheme.gsNavy)
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            doc.displayFullName,
                            key: Key('clinic_doctors_tab_name_${doc.id}'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              height: 1.25,
                              color: AppTheme.textDark,
                            ),
                            softWrap: true,
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF059669).withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'Associated',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF059669),
                                  ),
                                ),
                              ),
                              if (doc.qualification.trim().isNotEmpty)
                                Text(
                                  doc.qualification,
                                  style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${doc.specialty} • Doctor ID: ${doc.id}',
                            style: const TextStyle(fontSize: 12, color: AppTheme.textMedium),
                            softWrap: true,
                          ),
                          ...() {
                            final assocClinics = doc.resolveAssociatedClinicContacts(_problemService.allClinics);
                            if (assocClinics.isEmpty) {
                              if (doc.phone.trim().isEmpty) return const <Widget>[];
                              return <Widget>[
                                const SizedBox(height: 3),
                                Row(
                                  children: [
                                    const Icon(Icons.phone_outlined, size: 13, color: Color(0xFF047857)),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        doc.phone.trim(),
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF047857)),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ];
                            }
                            return assocClinics.map((c) {
                              final cName = (c['clinicName'] ?? '').trim();
                              final cPhone = (c['phone'] ?? '').trim();
                              return Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 2,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (cName.isNotEmpty)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.local_hospital_outlined, size: 13, color: AppTheme.gsNavy),
                                          const SizedBox(width: 4),
                                          Text(
                                            cName,
                                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                                          ),
                                        ],
                                      ),
                                    if (cPhone.isNotEmpty)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.phone_outlined, size: 13, color: Color(0xFF047857)),
                                          const SizedBox(width: 4),
                                          Text(
                                            cPhone,
                                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF047857)),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              );
                            }).toList();
                          }(),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => _openClinicDoctorProfile(doc),
                                icon: const Icon(Icons.visibility_outlined, size: 15),
                                label: const Text('View Profile', style: TextStyle(fontSize: 12)),
                              ),
                              TextButton.icon(
                                onPressed: () => _confirmRemoveDoctorFromClinic(context, doc),
                                icon: const Icon(Icons.link_off_rounded, size: 15, color: AppTheme.gsRed),
                                label: const Text('Remove', style: TextStyle(fontSize: 12, color: AppTheme.gsRed)),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildClinicProfileTab(
    BuildContext context, {
    required ClinicModel? clinic,
    required String clinicId,
    required String clinicName,
    required String clinicLocation,
    String coverImageUrl = '',
    Uint8List? coverImageBytes,
    required int attachedDoctorsCount,
    required int totalAppointmentsCount,
    required int pendingAppointmentsCount,
    required int completedAppointmentsCount,
    Map<String, int> statusCounts = const {},
    required VoidCallback onEditDetails,
    required VoidCallback onOpenFullProfile,
    VoidCallback? onReferPatient,
    required Future<void> Function() onRefresh,
  }) {
    final sessionMeta = SessionService().currentSession?.metadata ?? const <String, dynamic>{};
    final addr = (clinic?.displayAddress.isNotEmpty == true)
        ? clinic!.displayAddress
        : (clinicLocation.isNotEmpty
            ? clinicLocation
            : (sessionMeta['clinicAddress'] ?? sessionMeta['location'] ?? '').toString());
    final city = (clinic?.city.isNotEmpty == true) ? clinic!.city : (sessionMeta['city'] ?? '').toString();
    final district = (clinic?.district.isNotEmpty == true) ? clinic!.district : (sessionMeta['district'] ?? '').toString();
    final state = (clinic?.state.isNotEmpty == true) ? clinic!.state : (sessionMeta['state'] ?? '').toString();
    final pincode = (clinic?.pincode.isNotEmpty == true) ? clinic!.pincode : (sessionMeta['pincode'] ?? '').toString();
    final country = (clinic?.country.isNotEmpty == true) ? clinic!.country : ((sessionMeta['country'] ?? 'India').toString().trim().isNotEmpty ? (sessionMeta['country'] ?? 'India').toString().trim() : 'India');
    final placeId = (clinic?.placeId.isNotEmpty == true) ? clinic!.placeId : (sessionMeta['placeId'] ?? sessionMeta['place_id'] ?? '').toString();
    final double? lat = clinic?.latitude ?? double.tryParse((sessionMeta['latitude'] ?? '').toString());
    final double? lng = clinic?.longitude ?? double.tryParse((sessionMeta['longitude'] ?? '').toString());
    final hasCoords = ClinicDirectionsHelper.hasValidCoordinates(lat, lng);
    final savedMapsUrl = ClinicDirectionsHelper.extractSavedMapsUrl(placeId: placeId) ?? '';
    final hasMapsLink = savedMapsUrl.isNotEmpty;

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (coverImageBytes != null || coverImageUrl.trim().isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      key: const Key('clinic_profile_tab_cover_photo'),
                      height: 150,
                      width: double.infinity,
                      child: coverImageBytes != null
                          ? Image.memory(coverImageBytes, fit: BoxFit.cover)
                          : GsCachedNetworkImage(
                              imageUrl: coverImageUrl.trim(),
                              fit: BoxFit.cover,
                              cacheWidth: 800,
                              errorWidget: const SizedBox.shrink(),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    const Icon(Icons.local_hospital_rounded, color: AppTheme.gsNavy, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        clinicName.isNotEmpty ? clinicName : 'Clinic Profile',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(
                      onPressed: onOpenFullProfile,
                      child: const Text('Account Settings'),
                    ),
                  ],
                ),
                const Divider(height: 18),
                Text('Address: ${addr.isNotEmpty ? addr : 'Not provided'}', style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 4),
                Text(
                  'Location: ${[city, district.toLowerCase() == city.toLowerCase() ? '' : district, state, pincode, country].where((e) => e.trim().isNotEmpty).join(', ').isNotEmpty ? [city, district.toLowerCase() == city.toLowerCase() ? '' : district, state, pincode, country].where((e) => e.trim().isNotEmpty).join(', ') : 'Not provided'}',
                  style: const TextStyle(fontSize: 13, color: AppTheme.textMedium),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(label: Text('Doctors: $attachedDoctorsCount')),
                    Chip(label: Text('Appointments: $totalAppointmentsCount')),
                    Chip(label: Text('Pending: $pendingAppointmentsCount')),
                    Chip(label: Text('Confirmed: ${statusCounts['Confirmed'] ?? 0}')),
                    Chip(label: Text('Completed: $completedAppointmentsCount')),
                    Chip(label: Text('Cancelled: ${statusCounts['Cancelled'] ?? 0}')),
                    Chip(label: Text('Rejected: ${statusCounts['Rejected'] ?? 0}')),
                    if ((statusCounts['In Progress'] ?? 0) > 0)
                      Chip(label: Text('In Progress: ${statusCounts['In Progress']}')),
                    if ((statusCounts['Delayed'] ?? 0) > 0)
                      Chip(label: Text('Delayed: ${statusCounts['Delayed']}')),
                    if ((statusCounts['Rescheduled'] ?? 0) > 0)
                      Chip(label: Text('Rescheduled: ${statusCounts['Rescheduled']}')),
                    if ((statusCounts['No Show'] ?? 0) > 0)
                      Chip(label: Text('No Show: ${statusCounts['No Show']}')),
                  ],
                ),
                if ((clinic?.services.isNotEmpty == true) ||
                    (sessionMeta['departments'] is List && (sessionMeta['departments'] as List).isNotEmpty)) ...[
                  const SizedBox(height: 12),
                  Column(
                    key: const Key('clinic_profile_tab_departments_section'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Departments',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: (() {
                          final raw = (clinic?.services.isNotEmpty == true)
                              ? clinic!.services
                              : (sessionMeta['departments'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
                          final sorted = List<String>.from(raw)
                            ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
                          return sorted.map((dept) => Chip(
                                label: Text(dept, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                backgroundColor: const Color(0x14012A58),
                                visualDensity: VisualDensity.compact,
                              )).toList();
                        })(),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                if (hasMapsLink || hasCoords)
                  OsmLocationPreviewCard(
                    latitude: lat,
                    longitude: lng,
                    mapsUrl: savedMapsUrl,
                    title: clinicName.isNotEmpty ? clinicName : 'Clinic Location',
                    subtitle: addr,
                    mapHeight: 160,
                    onChangeLocation: () async {
                      final picked = await MapLocationPickerDialog.show(
                        context: context,
                        initialLat: lat,
                        initialLng: lng,
                        initialAddress: addr,
                        initialCity: city,
                        initialDistrict: district,
                        initialState: state,
                        initialPincode: pincode,
                        initialCountry: country,
                        initialPlaceId: placeId,
                        initialMapsUrl: savedMapsUrl,
                        isDentist: false,
                      );
                      if (picked != null && clinicId.isNotEmpty) {
                        final savedAddr = picked.address.isNotEmpty ? picked.address : addr;
                        final savedCity = picked.city.isNotEmpty ? picked.city : city;
                        final savedDistrict = picked.district.isNotEmpty ? picked.district : district;
                        final savedState = picked.state.isNotEmpty ? picked.state : state;
                        final savedPin = picked.pincode.isNotEmpty ? picked.pincode : pincode;
                        final savedCountry = picked.country.isNotEmpty ? picked.country : country;
                        final savedPlaceId = picked.placeId.isNotEmpty ? picked.placeId : placeId;
                        final clearOldCoords = picked.latitude == null || picked.longitude == null;
                        await ApiService().updateClinicProfileDetails(
                          clinicId: clinicId,
                          clinicName: clinicName,
                          clinicAddress: savedAddr,
                          city: savedCity,
                          district: savedDistrict,
                          state: savedState,
                          pincode: savedPin,
                          country: savedCountry,
                          latitude: picked.latitude,
                          longitude: picked.longitude,
                          placeId: savedPlaceId,
                          clearLocation: clearOldCoords,
                        );
                        if (SessionService().currentSession?.role.toLowerCase().contains('clinic') == true) {
                          await SessionService().updateSessionUser(
                            additionalMetadata: {
                              'clinicAddress': savedAddr,
                              'location': savedAddr,
                              'city': savedCity,
                              'district': savedDistrict,
                              'state': savedState,
                              'pincode': savedPin,
                              'country': savedCountry,
                              if (picked.latitude != null) 'latitude': picked.latitude else 'latitude': null,
                              if (picked.longitude != null) 'longitude': picked.longitude else 'longitude': null,
                              'placeId': savedPlaceId,
                              'mapsUrl': picked.mapsUrl,
                            },
                          );
                        }
                        await onRefresh();
                      }
                    },
                    onOpenGoogleMaps: () => ClinicDirectionsHelper.launchGoogleMaps(
                      context: context,
                      latitude: lat,
                      longitude: lng,
                      mapsUrl: savedMapsUrl,
                      placeId: placeId,
                      clinicAddress: addr,
                      clinicName: clinicName,
                      city: city,
                      district: district,
                      state: state,
                      pincode: pincode,
                    ),
                    onOpenDirections: () => ClinicDirectionsHelper.launchDirections(
                      context: context,
                      latitude: lat,
                      longitude: lng,
                      mapsUrl: savedMapsUrl,
                      placeId: placeId,
                      clinicAddress: addr,
                      clinicName: clinicName,
                      city: city,
                      state: state,
                      pincode: pincode,
                    ),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await MapLocationPickerDialog.show(
                        context: context,
                        initialAddress: addr,
                        initialCity: city,
                        initialDistrict: district,
                        initialState: state,
                        initialPincode: pincode,
                        initialCountry: country,
                        initialPlaceId: placeId,
                        initialMapsUrl: savedMapsUrl,
                        isDentist: false,
                      );
                      if (picked != null && clinicId.isNotEmpty) {
                        final savedAddr = picked.address.isNotEmpty ? picked.address : addr;
                        final savedCity = picked.city.isNotEmpty ? picked.city : city;
                        final savedDistrict = picked.district.isNotEmpty ? picked.district : district;
                        final savedState = picked.state.isNotEmpty ? picked.state : state;
                        final savedPin = picked.pincode.isNotEmpty ? picked.pincode : pincode;
                        final savedCountry = picked.country.isNotEmpty ? picked.country : country;
                        final savedPlaceId = picked.placeId.isNotEmpty ? picked.placeId : placeId;
                        final clearOldCoords = picked.latitude == null || picked.longitude == null;
                        await ApiService().updateClinicProfileDetails(
                          clinicId: clinicId,
                          clinicName: clinicName,
                          clinicAddress: savedAddr,
                          city: savedCity,
                          district: savedDistrict,
                          state: savedState,
                          pincode: savedPin,
                          country: savedCountry,
                          latitude: picked.latitude,
                          longitude: picked.longitude,
                          placeId: savedPlaceId,
                          clearLocation: clearOldCoords,
                        );
                        if (SessionService().currentSession?.role.toLowerCase().contains('clinic') == true) {
                          await SessionService().updateSessionUser(
                            additionalMetadata: {
                              'clinicAddress': savedAddr,
                              'location': savedAddr,
                              'city': savedCity,
                              'district': savedDistrict,
                              'state': savedState,
                              'pincode': savedPin,
                              'country': savedCountry,
                              if (picked.latitude != null) 'latitude': picked.latitude else 'latitude': null,
                              if (picked.longitude != null) 'longitude': picked.longitude else 'longitude': null,
                              'placeId': savedPlaceId,
                              'mapsUrl': picked.mapsUrl,
                            },
                          );
                        }
                        await onRefresh();
                      }
                    },
                    icon: const Icon(Icons.add_link_rounded),
                    label: const Text('Add Google Maps / GMB Link'),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: onEditDetails,
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Edit Clinic Details'),
                    ),
                    if (onReferPatient != null)
                      OutlinedButton.icon(
                        key: const Key('clinic_profile_tab_refer_patient_btn'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.gsNavy,
                          side: const BorderSide(color: AppTheme.gsNavy),
                        ),
                        onPressed: onReferPatient,
                        icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                        label: const Text('Refer Patient'),
                      ),
                    OutlinedButton.icon(
                      key: const Key('clinic_profile_tab_share_app_btn'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.gsNavy,
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      onPressed: () => ShareAppSection.openClinicShareApp(context),
                      icon: const Icon(Icons.share_rounded, size: 16),
                      label: const Text('Share App'),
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

  Set<String> _computeOverlappingBookingIds(
    List<PatientConsultationRequest> bookings,
  ) {
    final slotCounts = <String, int>{};
    String keyFor(PatientConsultationRequest b) {
      final slot = (b.confirmedTimeSlot ?? '').trim().toLowerCase();
      if (slot.isEmpty) return '';
      final doc = (b.assignedDoctorId ??
              b.assignedDoctorName ??
              b.preferredDoctorName ??
              '')
          .trim()
          .toLowerCase();
      final date = (b.confirmedDate ?? '').trim().toLowerCase();
      return '$doc|$date|$slot';
    }

    for (final b in bookings) {
      final cat = GsHealthClinicBookingsView.normalizeCategory(b.status);
      if (cat == 'Cancelled') continue;
      final k = keyFor(b);
      if (k.isEmpty) continue;
      slotCounts[k] = (slotCounts[k] ?? 0) + 1;
    }

    final overlaps = <String>{};
    for (final b in bookings) {
      final cat = GsHealthClinicBookingsView.normalizeCategory(b.status);
      if (cat == 'Cancelled') continue;
      final k = keyFor(b);
      if (k.isNotEmpty && (slotCounts[k] ?? 0) > 1) {
        overlaps.add(b.id);
      }
    }
    return overlaps;
  }

  Future<void> _toggleClinicDoctorStatus(DoctorModel doc) async {
    final isActive = doc.status.toLowerCase() != 'offline' &&
        doc.status.toLowerCase() != 'inactive';
    final nextStatus = isActive ? 'Inactive' : 'Available';
    final res = await _problemService.updateDoctorProfessionalProfile(
      doctorId: doc.id,
      status: nextStatus,
    );
    if (mounted) {
      setState(() {});
      final ok = res['success'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? '${doc.name} is now ${isActive ? 'Inactive' : 'Active'}.'
                : (res['message'] ?? 'Failed to update doctor status.').toString(),
          ),
          backgroundColor: ok ? AppTheme.gsNavy : const Color(0xFFFE3434),
        ),
      );
    }
  }

  Future<void> _handleConfirmBooking(PatientConsultationRequest booking) async {
    if (_processingBookingIds.contains(booking.id)) return;
    setState(() => _processingBookingIds.add(booking.id));
    try {
      final res = await _problemService.confirmBookingByClinic(booking.id);
      if (!mounted) return;
      final ok = res['success'] == true;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res['message']?.toString() ??
                  'Could not confirm booking for ${booking.patientName}.',
            ),
            backgroundColor: AppTheme.gsRed,
          ),
        );
        return;
      }

      final wa = res['whatsappNotification'] is Map
          ? Map<String, dynamic>.from(res['whatsappNotification'] as Map)
          : const <String, dynamic>{};
      final waStatus = (wa['whatsappStatus'] ?? '').toString().trim();
      final waStatusLower = waStatus.toLowerCase();
      final waConfigured = wa['providerConfigured'] == true;
      final hasPatientPhone =
          AppointmentWhatsAppHelper.formatWhatsAppDigits(booking.patientPhone)
              .isNotEmpty;

      String snackText;
      Color snackColor = AppTheme.gsNavy;
      bool showManualWaAction = false;

      if (waStatusLower == 'sent' || waStatusLower == 'delivered') {
        snackText =
            'Booking confirmed for ${booking.patientName}. WhatsApp confirmation $waStatus.';
        snackColor = const Color(0xFF047857);
      } else if (waStatusLower == 'alreadysent') {
        snackText =
            'Booking confirmed for ${booking.patientName}. WhatsApp confirmation already sent.';
      } else if (waStatusLower == 'failed') {
        final reason = (wa['failureReason'] ?? wa['error'] ?? '').toString().trim();
        snackText =
            'Booking confirmed for ${booking.patientName}. WhatsApp notification failed${reason.isNotEmpty ? ": $reason" : "."}';
        snackColor = const Color(0xFFB45309);
        showManualWaAction = hasPatientPhone;
      } else if (!waConfigured) {
        snackText =
            'Booking confirmed for ${booking.patientName}. WhatsApp auto-send is not configured — tap WhatsApp to send manually.';
        showManualWaAction = hasPatientPhone;
      } else {
        snackText = 'Booking confirmed for ${booking.patientName}.';
        showManualWaAction = hasPatientPhone;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(snackText),
          backgroundColor: snackColor,
          duration: const Duration(seconds: 5),
          action: showManualWaAction
              ? SnackBarAction(
                  label: 'WhatsApp',
                  textColor: Colors.white,
                  onPressed: () {
                    if (!mounted) return;
                    final effectiveClinicName =
                        _displayClinicName.isNotEmpty
                            ? _displayClinicName
                            : (booking.displayDoctorClinic.isNotEmpty
                                ? booking.displayDoctorClinic
                                : 'GS Health Clinic');
                    DoctorAppointmentWhatsAppDialog.show(
                      context,
                      appointmentId: booking.id,
                      patientName: booking.patientName,
                      patientPhone: booking.patientPhone,
                      doctorName: booking.displayDoctorName,
                      clinicName: effectiveClinicName,
                      clinicContactNumber: booking.displayClinicPhone,
                      appointmentDate: (booking.confirmedDate ?? '').split('T').first,
                      appointmentTime: booking.confirmedTimeSlot ?? 'Scheduled',
                      consultationMode: booking.displayConsultationMode,
                      problemCategory: booking.problemCategory,
                      statusLabel: 'Confirmed',
                    );
                  },
                )
              : null,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _processingBookingIds.remove(booking.id));
      }
    }
  }

  Future<void> _handleCancelBookingWithDialog(
    PatientConsultationRequest booking,
  ) async {
    if (_processingBookingIds.contains(booking.id)) return;
    final reason = await showCancelClinicBookingDialog(
      context,
      patientName: booking.patientName,
    );
    if (reason == null || !mounted) return;

    setState(() => _processingBookingIds.add(booking.id));
    try {
      await _problemService.cancelBookingByClinic(booking.id, reason: reason);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Booking cancelled for ${booking.patientName}.'),
            backgroundColor: AppTheme.gsRed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _processingBookingIds.remove(booking.id));
      }
    }
  }

  // ignore: unused_element
  Widget _legacyUnusedClinicScaffold(BuildContext context) {
    final theme = Theme.of(context);

    final allClinics = _problemService.allClinics;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        centerTitle: true,
        leading: Navigator.of(context).canPop()
            ? IconButton(
                icon: const Icon(Icons.arrow_back, color: Color(0xFF0F172A)),
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).pop(),
              )
            : null,
        title: const GsHealthLogo(
          height: 54,
          responsive: false,
          alignment: Alignment.center,
        ),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: allClinics.length > 1
                    ? PopupMenuButton<String>(
                        tooltip: 'Switch Clinic',
                        initialValue: _currentClinicName,
                        onSelected: (val) {
                          setState(() {
                            _selectedClinicOverride = val;
                          });
                        },
                        itemBuilder: (ctx) => allClinics
                            .map((c) => PopupMenuItem(
                                  value: c.clinicName,
                                  child: Text(c.clinicName, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                                ))
                            .toList(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF012A58).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF012A58).withValues(alpha: 0.2)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  _currentClinicName,
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF012A58)),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(Icons.arrow_drop_down, size: 16, color: Color(0xFF012A58)),
                            ],
                          ),
                        ),
                      )
                    : Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF012A58).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _currentClinicName,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF012A58)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: Color(0xFFFE3434)),
            tooltip: 'Log Out',
            onPressed: () async {
              await SessionService().clearSession();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Logged out of Clinic workspace.'),
                  duration: Duration(seconds: 2),
                ),
              );
              context.go('/login');
            },
          ),
        ],
      ),
      body: IndexedStack(
        index: _currentIndex,
        children: [
          _buildOverviewTab(theme),
          _buildDoctorsTab(theme),
          _buildDepartmentsTab(theme),
          _buildAppointmentsTab(theme),
          _buildServicesTab(theme),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        type: BottomNavigationBarType.fixed,
        selectedItemColor: const Color(0xFF012A58),
        unselectedItemColor: Colors.grey.shade600,
        selectedFontSize: 11.5,
        unselectedFontSize: 11,
        onTap: (index) {
          setState(() {
            _currentIndex = index;
          });
        },
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.dashboard_outlined), label: 'Overview'),
          BottomNavigationBarItem(icon: Icon(Icons.people_alt_outlined), label: 'Doctors'),
          BottomNavigationBarItem(icon: Icon(Icons.apartment_rounded), label: 'Departments'),
          BottomNavigationBarItem(icon: Icon(Icons.calendar_month_outlined), label: 'Appointments'),
          BottomNavigationBarItem(icon: Icon(Icons.list_alt), label: 'Services'),
        ],
      ),
    );
  }

  Widget _buildOverviewTab(ThemeData theme) {
    final doctors = _problemService.allDoctors;
    final requests = _problemService.requests;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Clinic Insights', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
          
          // Row of stats cards
          Row(
            children: [
              Expanded(
                child: _buildMetricCard('${doctors.length}', 'Attached Doctors', const Color(0xFF012A58), theme),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildMetricCard('${_problemService.clinicDepartments.length}', 'Active Departments', const Color(0xFF012A58), theme),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildMetricCard('${requests.length}', 'Total Bookings', const Color(0xFF012A58), theme),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Working hours card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.watch_later_outlined, color: Color(0xFF012A58)),
                      const SizedBox(width: 8),
                      Text('Working Hours', style: theme.textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Monday - Friday'),
                      Text('09:00 AM - 08:00 PM', style: TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const Divider(height: 24),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Saturday'),
                      Text('10:00 AM - 05:00 PM', style: TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // Platform active subscription details
          Card(
            color: const Color(0xFF0F172A),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Premium subscription', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      SizedBox(height: 4),
                      Text('Renew date: Aug 24, 2026', style: TextStyle(color: Colors.grey, fontSize: 12)),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFE3434),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text('ACTIVE', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                  )
                ],
              ),
            ),
          )
        ],
      ),
    );
  }

  Widget _buildMetricCard(String val, String label, Color color, ThemeData theme) {
    return Card(
      elevation: 0,
      color: color.withValues(alpha: 0.05),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: color.withValues(alpha: 0.15)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(val, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: color)),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      ),
    );
  }

  Widget _buildDoctorsTab(ThemeData theme) {
    final clinicDocs = _clinicDoctors;
    final doctors = clinicDocs.where((d) {
      final matchesDept = _selectedDoctorDepartmentFilter == 'All' ||
          MedicalSpecialtyModel.matchesSpecialtyFilter(
            d.specialty,
            _selectedDoctorDepartmentFilter,
            specialties: _problemService.specialties,
          );
      final matchesSearch = DoctorSearchHelper.matchesDoctorModel(
        d,
        _searchDoctorQuery,
      );
      return matchesDept && matchesSearch;
    }).toList();

    final filterChips = <String>['All', ..._problemService.clinicDepartments];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Clinic Header & Add Doctor
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Attached Doctors (${doctors.length})',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'Doctors registered & associated with $_currentClinicName',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              key: const Key('clinic_add_doctor_button'),
              icon: const Icon(Icons.add, size: 16, color: Colors.white),
              label: const Text('Add Doctor', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF012A58),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => _showAddDoctorDialog(context),
            )
          ],
        ),
        const SizedBox(height: 12),

        // Search Doctor Input
        TextField(
          onChanged: (val) => setState(() => _searchDoctorQuery = val),
          decoration: InputDecoration(
            hintText: 'Search doctor by name or specialty...',
            prefixIcon: const Icon(Icons.search, size: 20, color: Color(0xFF012A58)),
            suffixIcon: _searchDoctorQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => setState(() => _searchDoctorQuery = ''),
                  )
                : null,
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
        const SizedBox(height: 12),

        // Department filter chips
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: filterChips.map((dept) {
              final selected = _selectedDoctorDepartmentFilter == dept;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(dept, style: TextStyle(fontSize: 11.5, color: selected ? Colors.white : Colors.black87)),
                  selected: selected,
                  selectedColor: const Color(0xFF012A58),
                  onSelected: (_) => setState(() => _selectedDoctorDepartmentFilter = dept),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 14),

        if (doctors.isEmpty)
          Container(
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                const Icon(Icons.medical_services_outlined, size: 40, color: Colors.grey),
                const SizedBox(height: 12),
                const Text('No Doctors Associated with this Clinic', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 6),
                Text(
                  'Click "Add Doctor" above to register or associate a doctor with $_currentClinicName.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          )
        else
          ...doctors.map((doc) => _buildDoctorListRow(doc)),
      ],
    );
  }

  void _openClinicDoctorProfile(DoctorModel doc) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DoctorProfileScreen(
          doctor: doc,
          isClinicView: true,
          onAdminEditDoctor: () => _showEditClinicDoctorDialog(context, doc),
          onClinicRemoveDoctor: () => _confirmRemoveDoctorFromClinic(context, doc),
        ),
      ),
    );
  }

  Widget _buildDoctorListRow(DoctorModel doc) {
    final isAvailable = doc.status.toLowerCase() == 'available';
    final statusColor = isAvailable ? const Color(0xFF012A58) : const Color(0xFFFE3434);
    final statusText = isAvailable ? 'Active' : (doc.status.isNotEmpty ? doc.status : 'Inactive');

    final rawInitial = doc.name.replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '').trim();
    final initial = rawInitial.isNotEmpty ? rawInitial[0].toUpperCase() : 'D';

    return Card(
      key: Key('clinic_doctor_card_${doc.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 0,
      color: Colors.white,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openClinicDoctorProfile(doc),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // Doctor Profile Image (CircleAvatar)
                  GestureDetector(
                    key: Key('clinic_doctor_image_${doc.id}'),
                    onTap: () => _openClinicDoctorProfile(doc),
                    child: CircleAvatar(
                      radius: 24,
                      backgroundColor: const Color(0xFF012A58).withValues(alpha: 0.12),
                      backgroundImage: doc.photoBytes != null ? MemoryImage(doc.photoBytes!) : null,
                      child: doc.photoBytes == null
                          ? Text(
                              initial,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                                color: Color(0xFF012A58),
                              ),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Doctor Full Name & Specialty
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        GestureDetector(
                          key: Key('clinic_doctor_name_${doc.id}'),
                          onTap: () => _openClinicDoctorProfile(doc),
                          child: Text(
                            doc.displayFullName,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, height: 1.25),
                            softWrap: true,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          doc.specialty,
                          style: const TextStyle(fontSize: 12, color: Color(0xFF012A58), fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (doc.qualification.isNotEmpty)
                          Text(
                            doc.qualification,
                            style: const TextStyle(fontSize: 11, color: Colors.black54),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ...() {
                          final assocClinics = doc.resolveAssociatedClinicContacts(_problemService.allClinics);
                          return assocClinics.map((c) {
                            final cName = (c['clinicName'] ?? '').trim();
                            final cPhone = (c['phone'] ?? '').trim();
                            if (cName.isEmpty && cPhone.isEmpty) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Row(
                                children: [
                                  const Icon(Icons.phone_outlined, size: 12, color: Color(0xFF047857)),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text(
                                      [
                                        if (cName.isNotEmpty) cName,
                                        if (cPhone.isNotEmpty) cPhone,
                                      ].join(' • '),
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF047857),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList();
                        }(),
                      ],
                    ),
                  ),
                  // Active / Inactive Status Badge
                  InkWell(
                    key: Key('clinic_status_toggle_${doc.id}'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () async {
                      final newStatus = isAvailable ? 'Inactive' : 'Available';
                      final res = await _problemService.updateDoctorProfessionalProfile(
                        doctorId: doc.id,
                        status: newStatus,
                      );
                      if (!mounted) return;
                      setState(() {});
                      final ok = res['success'] == true;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            ok
                                ? '${doc.displayFullName} status updated to $newStatus'
                                : (res['message'] ?? 'Failed to update doctor status.').toString(),
                          ),
                          backgroundColor: ok ? AppTheme.gsNavy : const Color(0xFFFE3434),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            statusText,
                            style: TextStyle(fontSize: 11, color: statusColor, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              const SizedBox(height: 8),

              // Action Toolbar: View Profile, Edit, Availability, Remove
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  OutlinedButton.icon(
                    key: Key('clinic_view_profile_${doc.id}'),
                    onPressed: () => _openClinicDoctorProfile(doc),
                    icon: const Icon(Icons.person_outline_rounded, size: 14, color: Color(0xFF012A58)),
                    label: const Text('View Profile', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF012A58))),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF012A58)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                  Row(
                    children: [
                      IconButton(
                        key: Key('clinic_edit_button_${doc.id}'),
                        tooltip: 'Edit Doctor Details',
                        icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF64748B)),
                        onPressed: () => _showEditClinicDoctorDialog(context, doc),
                      ),
                      IconButton(
                        key: Key('clinic_slots_button_${doc.id}'),
                        tooltip: 'Update Availability Slots',
                        icon: const Icon(Icons.event_available_rounded, size: 18, color: Color(0xFF012A58)),
                        onPressed: () => DoctorSlotManagementDialog.show(context, initialDoctor: doc),
                      ),
                      IconButton(
                        key: Key('clinic_remove_button_${doc.id}'),
                        tooltip: 'Remove Doctor from Clinic',
                        icon: const Icon(Icons.person_remove_outlined, size: 18, color: Color(0xFFFE3434)),
                        onPressed: () => _confirmRemoveDoctorFromClinic(context, doc),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDepartmentsTab(ThemeData theme) {
    final activeSpecs = _problemService.activeSpecialties;
    final enabledDepts = _problemService.clinicDepartments;
    final customDeptCtrl = TextEditingController();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Medical Departments (${enabledDepts.length})',
                style: theme.textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ElevatedButton.icon(
              icon: const Icon(Icons.add_business_rounded, size: 16, color: Colors.white),
              label: const Text('Add Department', style: TextStyle(color: Colors.white, fontSize: 12)),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF012A58)),
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    title: const Text('Add Clinic Department', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    content: TextField(
                      controller: customDeptCtrl,
                      decoration: InputDecoration(
                        labelText: 'Department / Specialty Name',
                        hintText: 'e.g. Cardiology or Nephrology',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.of(dialogCtx).pop(), child: const Text('Cancel')),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF012A58)),
                        onPressed: () async {
                          final val = customDeptCtrl.text.trim();
                          if (val.isNotEmpty) {
                            await _problemService.addClinicDepartment(val);
                            if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                          }
                        },
                        child: const Text('Save Department', style: TextStyle(color: Colors.white)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'Enable or disable medical specialties offered at this clinic and view attached specialists per department.',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 16),
        ...activeSpecs.map((spec) {
          final isEnabled = enabledDepts.any((d) => d.toLowerCase() == spec.name.toLowerCase());
          final deptDoctors = _problemService.allDoctors
              .where((d) => MedicalSpecialtyModel.matchesSpecialtyFilter(d.specialty, spec.name, specialties: _problemService.specialties))
              .toList();
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF012A58).withValues(alpha: 0.12),
                child: Icon(spec.iconData, color: const Color(0xFF012A58), size: 20),
              ),
              title: Text(spec.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              subtitle: Text(
                '${spec.department} • ${deptDoctors.length} Attached Doctor(s) • Default: ${spec.defaultQualifications}',
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: Switch(
                value: isEnabled,
                activeThumbColor: const Color(0xFF012A58),
                onChanged: (val) {
                  if (val) {
                    _problemService.addClinicDepartment(spec.name);
                  } else {
                    _problemService.removeClinicDepartment(spec.name);
                  }
                },
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildAppointmentsTab(ThemeData theme) {
    final clinicDocs = _clinicDoctors;
    final clinicDocNames = clinicDocs.map((d) => d.name.toLowerCase()).toSet();
    final clinicDocIds = clinicDocs.map((d) => d.id).toSet();
    final clinicNameClean = _currentClinicName.trim().toLowerCase();

    // Filter appointments associated with this clinic's doctors
    final allClinicAppointments = _problemService.requests.where((req) {
      final reqClinic = (req.assignedDoctorClinic ?? '').trim().toLowerCase();
      if (reqClinic.isNotEmpty && (reqClinic == clinicNameClean || clinicNameClean.contains(reqClinic) || reqClinic.contains(clinicNameClean))) {
        return true;
      }
      if (req.assignedDoctorId != null && clinicDocIds.contains(req.assignedDoctorId)) {
        return true;
      }
      if (req.assignedDoctorName != null && clinicDocNames.contains(req.assignedDoctorName!.toLowerCase())) {
        return true;
      }
      if (clinicNameClean.contains('gs health') || clinicNameClean.contains('partner clinic')) {
        return true;
      }
      return false;
    }).toList();

    // Doctor-wise filtering
    final filteredAppointments = allClinicAppointments.where((req) {
      if (_selectedAppointmentDoctor == 'All') return true;
      final docName = req.displayDoctorName.toLowerCase();
      final selName = _selectedAppointmentDoctor.toLowerCase();
      return docName == selName || docName.contains(selName) || (req.assignedDoctorId == _selectedAppointmentDoctor);
    }).toList();

    // Check for overlapping appointment slots across active appointments
    final slotCounts = <String, int>{};
    for (final appt in allClinicAppointments) {
      final s = appt.status.toUpperCase();
      if (s == 'CANCELLED' || s == 'REJECTED') continue;
      final docKey = appt.assignedDoctorId ?? appt.assignedDoctorName ?? 'Unassigned';
      final dateKey = appt.confirmedDate ?? appt.submittedAt.toIso8601String().split('T').first;
      final slotKey = (appt.confirmedTimeSlot ?? 'Pending').trim().toLowerCase();
      if (slotKey != 'pending' && slotKey.isNotEmpty) {
        final uniqueKey = '${docKey}_${dateKey}_$slotKey';
        slotCounts[uniqueKey] = (slotCounts[uniqueKey] ?? 0) + 1;
      }
    }
    final hasOverlaps = slotCounts.values.any((c) => c > 1);

    final doctorFilterOptions = <String>[
      'All',
      ...clinicDocs.map((d) => d.name),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Clinic Appointments (${allClinicAppointments.length})', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  const Text('Doctor-wise consultation schedules & booking management', style: TextStyle(fontSize: 11, color: Colors.grey)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Overlapping slot warning banner
        if (hasOverlaps)
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: const Color(0x14FE3434),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0x40FE3434)),
            ),
            child: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Color(0xFFFE3434), size: 22),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Overlapping Slot Alert Detected',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFFFE3434)),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Multiple bookings exist for the same doctor, date, and time slot. Reschedule conflicting slots to avoid patient wait times.',
                        style: TextStyle(fontSize: 11, color: Colors.black87),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

        // Doctor-wise filter strip
        if (doctorFilterOptions.length > 1) ...[
          const Text('Filter by Doctor Schedule:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: doctorFilterOptions.map((docName) {
                final selected = _selectedAppointmentDoctor == docName;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(
                      docName,
                      style: TextStyle(fontSize: 11.5, color: selected ? Colors.white : Colors.black87),
                    ),
                    selected: selected,
                    selectedColor: const Color(0xFF012A58),
                    onSelected: (_) => setState(() => _selectedAppointmentDoctor = docName),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
        ],

        if (filteredAppointments.isEmpty)
          Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Column(
              children: [
                Icon(Icons.calendar_month_outlined, size: 36, color: Colors.grey),
                SizedBox(height: 10),
                Text('No Appointments Scheduled', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                SizedBox(height: 4),
                Text('Appointments for clinic doctors will appear here automatically.', style: TextStyle(fontSize: 11.5, color: Colors.grey)),
              ],
            ),
          )
        else
          ...filteredAppointments.map((req) {
            final isConfirmed = req.status.toUpperCase().contains('CONFIRM') || req.status.toUpperCase().contains('ACCEPT');
            final isCancelled = req.status.toUpperCase() == 'CANCELLED';

            final docKey = req.assignedDoctorId ?? req.assignedDoctorName ?? 'Unassigned';
            final dateKey = req.confirmedDate ?? req.submittedAt.toIso8601String().split('T').first;
            final slotKey = (req.confirmedTimeSlot ?? 'Pending').trim().toLowerCase();
            final isConflicted = !isCancelled && slotKey != 'pending' && (slotCounts['${docKey}_${dateKey}_$slotKey'] ?? 0) > 1;

            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: isConflicted ? const Color(0x40FE3434) : const Color(0xFFE2E8F0),
                  width: isConflicted ? 1.5 : 1,
                ),
              ),
              color: Colors.white,
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: (isConflicted
                                  ? const Color(0xFFFE3434)
                                  : (isConfirmed ? const Color(0xFF012A58) : const Color(0xFF012A58)))
                              .withValues(alpha: 0.12),
                          child: Icon(
                            isConflicted
                                ? Icons.warning_rounded
                                : (isConfirmed ? Icons.event_available_rounded : Icons.schedule_rounded),
                            color: isConflicted
                                ? const Color(0xFFFE3434)
                                : (isConfirmed ? const Color(0xFF012A58) : const Color(0xFF012A58)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${req.patientName} • ${req.problemCategory}',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                'Doctor: ${req.displayDoctorName.isNotEmpty ? req.displayDoctorName : "Unassigned"} (${req.displayDoctorSpecialty.isNotEmpty ? req.displayDoctorSpecialty : "General"})',
                                style: const TextStyle(fontSize: 11.5, color: Color(0xFF012A58), fontWeight: FontWeight.w600),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '📅 ${req.confirmedDate ?? "Date pending"} • ⏰ ${req.confirmedTimeSlot ?? "Time pending"}',
                                style: const TextStyle(fontSize: 11, color: Colors.black54),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: (isCancelled
                                    ? Colors.grey
                                    : (isConfirmed ? const Color(0xFF012A58) : const Color(0xFFFE3434)))
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            req.status,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: isCancelled
                                  ? Colors.grey.shade700
                                  : (isConfirmed ? const Color(0xFF012A58) : const Color(0xFFFE3434)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (isConflicted) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0x14FE3434),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0x40FE3434)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.error_outline_rounded, size: 14, color: Color(0xFFFE3434)),
                            SizedBox(width: 5),
                            Text(
                              'Overlapping Slot Conflict with another patient',
                              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFFE3434)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  final Map<String, String> _procedurePrices = {
    'General Consultation & Checkup': '',
    'Tooth Decay / Cavity Filling': '',
    'Periodontics & Gum Care': '',
    'Tooth Extraction Surgery': '',
    'Root Canal Therapy (RCT)': '',
    'Orthodontic Consultation & Braces': '',
  };

  void _showAddDoctorDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final licenseCtrl = TextEditingController();
    final qualCtrl = TextEditingController();
    final expCtrl = TextEditingController();
    final bioCtrl = TextEditingController();
    final cityCtrl = TextEditingController();
    final pincodeCtrl = TextEditingController();

    String selectedSpecialty = 'General Medicine';
    final List<String> selectedDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri'];
    final List<String> selectedSlots = ['09:00 AM', '11:30 AM', '02:00 PM', '04:30 PM'];

    DoctorModel? detectedExistingDoctor;
    bool isSaving = false;
    String? saveError;

    final allDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final defaultSlotOptions = ['09:00 AM', '10:00 AM', '11:30 AM', '02:00 PM', '04:00 PM', '05:30 PM'];

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            void checkExisting() {
              final ph = phoneCtrl.text.trim();
              final em = emailCtrl.text.trim();
              final lic = licenseCtrl.text.trim();
              final match = _problemService.findExistingDoctor(
                phone: ph.length >= 10 ? ph : null,
                email: em.contains('@') ? em : null,
                licenseNumber: lic.isNotEmpty ? lic : null,
              );
              if (match?.id != detectedExistingDoctor?.id) {
                setModalState(() {
                  detectedExistingDoctor = match;
                  if (match != null) {
                    if (nameCtrl.text.trim().isEmpty) nameCtrl.text = match.name;
                    if (qualCtrl.text.trim().isEmpty) qualCtrl.text = match.qualification;
                    if (licenseCtrl.text.trim().isEmpty) licenseCtrl.text = match.licenseNumber;
                    if (bioCtrl.text.trim().isEmpty) bioCtrl.text = match.bio;
                    if (selectedSpecialty.isEmpty) selectedSpecialty = match.specialty;
                  }
                });
              }
            }

            final activeSpecNames = MedicalSpecialtyModel.buildCanonicalDoctorSpecialties(
              activeSpecialtyNames: _problemService.activeSpecialtyNames,
              extraSpecialties: [
                if (selectedSpecialty.trim().isNotEmpty) selectedSpecialty.trim(),
              ],
            );

            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580, maxHeight: 720),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF012A58).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.person_add_alt_1_rounded, color: Color(0xFF012A58), size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Add Attached Doctor',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A)),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'Add & Associate Doctor with $_currentClinicName',
                                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 20, color: Colors.grey),
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(height: 1),
                      const SizedBox(height: 12),

                      // Existing Doctor Detected Banner
                      if (detectedExistingDoctor != null)
                        Container(
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: const Color(0x14012A58),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0x40012A58)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.verified_user_rounded, color: Color(0xFF012A58), size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Existing GS HEALTH Doctor Found: ${detectedExistingDoctor!.name}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF012A58)),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Specialty: ${detectedExistingDoctor!.specialty} • Current: ${detectedExistingDoctor!.clinicName.isNotEmpty ? detectedExistingDoctor!.clinicName : "Independent"}\nAssociate with $_currentClinicName without creating a duplicate account.',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF012A58)),
                              ),
                            ],
                          ),
                        ),

                      // Form Fields Body
                      Expanded(
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Full Name & Profile Image Avatar Preview
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 22,
                                    backgroundColor: const Color(0xFF012A58).withValues(alpha: 0.15),
                                    child: Text(
                                      nameCtrl.text.trim().isNotEmpty
                                          ? nameCtrl.text.trim().replaceAll('Dr.', '').trim().characters.first.toUpperCase()
                                          : 'DR',
                                      style: const TextStyle(color: Color(0xFF012A58), fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextField(
                                      controller: nameCtrl,
                                      onChanged: (_) => setModalState(() {}),
                                      decoration: InputDecoration(
                                        labelText: 'Doctor Full Name *',
                                        hintText: 'e.g. Dr. Jane Miller',
                                        prefixIcon: const Icon(Icons.person_outline, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // Mobile Number & Email Address
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: phoneCtrl,
                                      keyboardType: TextInputType.phone,
                                      onChanged: (_) => checkExisting(),
                                      decoration: InputDecoration(
                                        labelText: 'Mobile Number *',
                                        hintText: 'e.g. 9876543210',
                                        prefixIcon: const Icon(Icons.phone_android_rounded, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: emailCtrl,
                                      keyboardType: TextInputType.emailAddress,
                                      onChanged: (_) => checkExisting(),
                                      decoration: InputDecoration(
                                        labelText: 'Email Address',
                                        hintText: 'e.g. jane@gshealth.com',
                                        prefixIcon: const Icon(Icons.email_outlined, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // Medical Specialty & Qualification
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: DropdownButtonFormField<String>(
                                      initialValue: activeSpecNames.contains(selectedSpecialty) ? selectedSpecialty : activeSpecNames.first,
                                      isExpanded: true,
                                      decoration: InputDecoration(
                                        labelText: 'Medical Specialty *',
                                        prefixIcon: const Icon(Icons.medical_services_outlined, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                      items: activeSpecNames
                                          .map((s) => DropdownMenuItem(
                                                value: s,
                                                child: Text(s, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis),
                                              ))
                                          .toList(),
                                      onChanged: (val) {
                                        if (val != null) {
                                          setModalState(() {
                                            selectedSpecialty = val;
                                            if (qualCtrl.text.trim().isEmpty) {
                                              qualCtrl.text = MedicalSpecialtyModel.getDefaultQualificationForSpecialty(val);
                                            }
                                          });
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      controller: qualCtrl,
                                      decoration: InputDecoration(
                                        labelText: 'Qualification',
                                        hintText: 'MBBS, MD',
                                        prefixIcon: const Icon(Icons.school_outlined, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // Registration Number & Years of Experience
                              Row(
                                children: [
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      controller: licenseCtrl,
                                      onChanged: (_) => checkExisting(),
                                      decoration: InputDecoration(
                                        labelText: 'Registration / License No.',
                                        hintText: 'e.g. MED-8849',
                                        prefixIcon: const Icon(Icons.badge_outlined, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 1,
                                    child: TextField(
                                      controller: expCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: InputDecoration(
                                        labelText: 'Years Exp.',
                                        hintText: '5',
                                        prefixIcon: const Icon(Icons.work_history_outlined, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // About / Bio
                              TextField(
                                controller: bioCtrl,
                                maxLines: 2,
                                decoration: InputDecoration(
                                  labelText: 'About / Professional Bio',
                                  hintText: 'Brief summary of clinical expertise and experience...',
                                  filled: true,
                                  fillColor: const Color(0xFFF8FAFC),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                              const SizedBox(height: 10),

                              // City & Pincode
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: cityCtrl,
                                      decoration: InputDecoration(
                                        labelText: 'City',
                                        hintText: 'e.g. Hyderabad',
                                        prefixIcon: const Icon(Icons.location_city_outlined, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: pincodeCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: InputDecoration(
                                        labelText: 'Pincode',
                                        hintText: 'e.g. 500032',
                                        prefixIcon: const Icon(Icons.pin_drop_outlined, size: 18),
                                        filled: true,
                                        fillColor: const Color(0xFFF8FAFC),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),

                              // Available Days selection chips
                              const Text('Available Consultation Days:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: allDays.map((day) {
                                  final isSel = selectedDays.contains(day);
                                  return FilterChip(
                                    label: Text(day, style: TextStyle(fontSize: 11, color: isSel ? Colors.white : Colors.black87)),
                                    selected: isSel,
                                    selectedColor: const Color(0xFF012A58),
                                    checkmarkColor: Colors.white,
                                    onSelected: (val) {
                                      setModalState(() {
                                        if (val) {
                                          selectedDays.add(day);
                                        } else {
                                          selectedDays.remove(day);
                                        }
                                      });
                                    },
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 10),

                              // Available Time Slots selection chips
                              const Text('Available Consultation Slots:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: defaultSlotOptions.map((slot) {
                                  final isSel = selectedSlots.contains(slot);
                                  return FilterChip(
                                    label: Text(slot, style: TextStyle(fontSize: 11, color: isSel ? Colors.white : Colors.black87)),
                                    selected: isSel,
                                    selectedColor: const Color(0xFF012A58),
                                    checkmarkColor: Colors.white,
                                    onSelected: (val) {
                                      setModalState(() {
                                        if (val) {
                                          selectedSlots.add(slot);
                                        } else {
                                          selectedSlots.remove(slot);
                                        }
                                      });
                                    },
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      if (saveError != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFE3434).withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFFE3434).withValues(alpha: 0.35)),
                          ),
                          child: Text(
                            saveError!,
                            style: const TextStyle(color: Color(0xFFFE3434), fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],

                      // Action Buttons
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSaving ? null : () => Navigator.of(dialogCtx).pop(),
                            child: const Text('Cancel'),
                          ),
                          const SizedBox(width: 8),
                          if (detectedExistingDoctor != null) ...[
                            ElevatedButton.icon(
                              key: const Key('clinic_associate_existing_doctor_button'),
                              icon: isSaving
                                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Icon(Icons.link_rounded, size: 16, color: Colors.white),
                              label: const Text('Associate Existing Doctor', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF012A58)),
                              onPressed: isSaving
                                  ? null
                                  : () async {
                                      setModalState(() {
                                        isSaving = true;
                                        saveError = null;
                                      });
                                      final res = await _problemService.associateDoctorWithClinicWithResult(
                                        clinicId: _resolvedClinic?.id ?? '',
                                        doctorId: detectedExistingDoctor!.id,
                                        clinicName: _displayClinicName.isNotEmpty
                                            ? _displayClinicName
                                            : (_currentClinicName.isNotEmpty ? _currentClinicName : detectedExistingDoctor!.clinicName),
                                        specialty: selectedSpecialty,
                                        consultationFee: detectedExistingDoctor!.consultationFee,
                                        availableDays: selectedDays,
                                        availableSlots: selectedSlots,
                                      );
                                      if (!dialogCtx.mounted) return;
                                      if (res['success'] != true) {
                                        setModalState(() {
                                          isSaving = false;
                                          saveError = (res['message'] ?? 'Failed to associate doctor with clinic.').toString();
                                        });
                                        return;
                                      }
                                      Navigator.of(dialogCtx).pop();
                                      if (!mounted) return;
                                      setState(() {});
                                      ScaffoldMessenger.of(this.context).showSnackBar(
                                        SnackBar(
                                          content: Text('Doctor ${detectedExistingDoctor!.name} associated with $_currentClinicName.'),
                                          backgroundColor: AppTheme.gsNavy,
                                        ),
                                      );
                                    },
                            ),
                          ] else ...[
                            ElevatedButton(
                              key: const Key('clinic_save_doctor_button'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.gsNavy,
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              onPressed: isSaving
                                  ? null
                                  : () async {
                                      final name = nameCtrl.text.trim();
                                      final phone = phoneCtrl.text.trim();
                                      final license = licenseCtrl.text.trim();
                                      final city = cityCtrl.text.trim();
                                      final pincode = pincodeCtrl.text.trim();
                                      if (name.isEmpty) {
                                        setModalState(() => saveError = 'Full Name is mandatory.');
                                        return;
                                      }
                                      final cleanPhone = phone.replaceAll(RegExp(r'[^0-9]'), '');
                                      if (cleanPhone.length < 10) {
                                        setModalState(() => saveError = 'Enter a valid 10-digit Contact Number.');
                                        return;
                                      }
                                      final expYears = int.tryParse(expCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 5;
                                      final qual = qualCtrl.text.trim().isNotEmpty
                                          ? qualCtrl.text.trim()
                                          : MedicalSpecialtyModel.getDefaultQualificationForSpecialty(selectedSpecialty);

                                      final resolvedClinicObj = _resolvedClinic;
                                      final targetClinic = (resolvedClinicObj?.clinicName.trim().isNotEmpty == true)
                                          ? resolvedClinicObj!.clinicName.trim()
                                          : (_displayClinicName.isNotEmpty ? _displayClinicName : _currentClinicName);

                                      setModalState(() {
                                        isSaving = true;
                                        saveError = null;
                                      });

                                      final res = await _problemService.addDoctorToClinicAndPersist(
                                        clinic: resolvedClinicObj,
                                        clinicName: targetClinic,
                                        name: name,
                                        phone: phone,
                                        email: emailCtrl.text.trim(),
                                        specialty: selectedSpecialty,
                                        qualification: qual,
                                        experienceYears: expYears,
                                        licenseNumber: license,
                                        consultationFee: '',
                                        bio: bioCtrl.text.trim(),
                                        city: city,
                                        pincode: pincode,
                                      );

                                      if (res['success'] == true) {
                                        if (!dialogCtx.mounted) return;
                                        Navigator.of(dialogCtx).pop();
                                        if (!mounted) return;
                                        setState(() {});
                                        ScaffoldMessenger.of(this.context).showSnackBar(
                                          SnackBar(
                                            content: Text('Doctor $name added and associated with ${targetClinic.isNotEmpty ? targetClinic : "Clinic"}.'),
                                            backgroundColor: AppTheme.gsNavy,
                                          ),
                                        );
                                      } else {
                                        if (dialogCtx.mounted) {
                                          setModalState(() {
                                            isSaving = false;
                                            saveError = (res['message'] ?? 'Failed to add doctor to clinic.').toString();
                                          });
                                        }
                                      }
                                    },
                              child: isSaving
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                    )
                                  : const Text('Save Doctor', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ],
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

  void _showEditClinicDoctorDialog(BuildContext context, DoctorModel doc) {
    final nameCtrl = TextEditingController(text: doc.name);
    final qualCtrl = TextEditingController(text: doc.qualification);
    final expCtrl = TextEditingController(text: '${doc.experienceYears}');
    final licenseCtrl = TextEditingController(text: doc.licenseNumber);
    final bioCtrl = TextEditingController(text: doc.bio);
    String selectedSpecialty = doc.specialty;
    String selectedStatus = doc.status;

    final activeSpecNames = <String>{
      doc.specialty,
      'General Medicine',
      ..._problemService.activeSpecialtyNames,
      'Dentistry',
    }.toList();

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              title: Text('Edit ${doc.name}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: 'Doctor Name',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: activeSpecNames.contains(selectedSpecialty) ? selectedSpecialty : activeSpecNames.first,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Medical Specialty',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: activeSpecNames
                          .map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontSize: 12))))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) setModalState(() => selectedSpecialty = val);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: qualCtrl,
                      decoration: InputDecoration(
                        labelText: 'Qualification',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: expCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Years Exp.',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: licenseCtrl,
                      decoration: InputDecoration(
                        labelText: 'Medical License Number',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: bioCtrl,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: 'About / Professional Bio',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: selectedStatus == 'Inactive' ? 'Inactive' : 'Available',
                      decoration: InputDecoration(
                        labelText: 'Doctor Status',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'Available', child: Text('Active / Available')),
                        DropdownMenuItem(value: 'Inactive', child: Text('Inactive / Suspended')),
                      ],
                      onChanged: (val) {
                        if (val != null) setModalState(() => selectedStatus = val);
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(dialogCtx).pop(), child: const Text('Cancel')),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF012A58)),
                  onPressed: () async {
                    final expYears = int.tryParse(expCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? doc.experienceYears;
                    final res = await _problemService.updateDoctorProfessionalProfile(
                      doctorId: doc.id,
                      name: nameCtrl.text.trim().isNotEmpty ? nameCtrl.text.trim() : doc.name,
                      specialty: selectedSpecialty,
                      qualification: qualCtrl.text.trim().isNotEmpty ? qualCtrl.text.trim() : doc.qualification,
                      experienceYears: expYears,
                      consultationFee: doc.consultationFee,
                      licenseNumber: licenseCtrl.text.trim().isNotEmpty ? licenseCtrl.text.trim() : doc.licenseNumber,
                      bio: bioCtrl.text.trim().isNotEmpty ? bioCtrl.text.trim() : doc.bio,
                      status: selectedStatus,
                    );
                    if (res['success'] != true) {
                      if (mounted) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(
                            content: Text((res['message'] ?? 'Failed to update doctor details.').toString()),
                            backgroundColor: const Color(0xFFFE3434),
                          ),
                        );
                      }
                      return;
                    }
                    if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                    if (!mounted) return;
                    setState(() {});
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(content: Text('✅ Doctor ${doc.name} details updated!')),
                    );
                  },
                  child: const Text('Save Changes', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _confirmRemoveDoctorFromClinic(BuildContext context, DoctorModel doc) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.person_remove_rounded, color: Color(0xFFFE3434), size: 22),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Remove Doctor from Clinic',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to remove ${doc.displayFullName} from $_currentClinicName?\n\nThis will disassociate the doctor from this clinic without deleting the doctor\'s global GS HEALTH account or patient consultation records.',
          style: const TextStyle(fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('confirm_remove_doctor_button'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFE3434),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final res = await _problemService.removeDoctorFromClinicWithResult(
                clinicId: _resolvedClinic?.id ?? '',
                doctorId: doc.id,
                clinicName: _currentClinicName,
              );
              if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
              if (!mounted) return;
              setState(() {});
              final ok = res['success'] == true;
              ScaffoldMessenger.of(this.context).showSnackBar(
                SnackBar(
                  content: Text(
                    ok
                        ? '${doc.displayFullName} was removed from $_currentClinicName. Global account preserved.'
                        : (res['message'] ?? 'Failed to remove doctor from clinic.').toString(),
                  ),
                  backgroundColor: ok ? const Color(0xFFFE3434) : const Color(0xFF991B1B),
                ),
              );
            },
            child: const Text('Remove Doctor'),
          ),
        ],
      ),
    );
  }

  Widget _buildServicesTab(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Clinical Services & Procedures', style: theme.textTheme.titleMedium),
        const SizedBox(height: 16),
        ..._procedurePrices.entries.map((entry) => _buildServicePricingRow(entry.key, entry.value)),
      ],
    );
  }

  Widget _buildServicePricingRow(String service, String price) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: const Icon(Icons.medical_services_outlined, color: Color(0xFF012A58)),
        title: Text(service, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: const Text('Duration: 45 Mins • Available at Clinic'),
      ),
    );
  }
}
