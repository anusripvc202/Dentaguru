import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../core/constants/api_constants.dart';
import '../../core/services/api_service.dart';
import '../../core/services/session_service.dart';
import '../../core/utils/edge_function_router.dart';
import 'admin_web_session_guard.dart';

/// Immutable snapshot of authoritative server-side Admin Dashboard counts.
/// Populated exclusively from `GET /api/v1/admin/dashboard-metrics`.
class AdminWebMetricsSnapshot {
  final int patients;
  final int doctors;
  final int? approvedDoctors;
  final int? activeDoctors;
  final int? inactiveDoctors;
  final int? availableDoctors;
  final int? busyDoctors;
  final int? unavailableDoctors;
  final int clinics;
  final int totalReferrals;
  final int pendingReferrals;
  final int totalAppointments;
  final int pendingAppointments;
  final int completedAppointments;
  final int cancelledAppointments;
  final int? activeCoordinators;
  final int doctorsPendingVerification;
  final int requestsAwaitingDoctor;
  final int districts;
  final int assignments;
  final String scope;
  final DateTime fetchedAt;

  const AdminWebMetricsSnapshot({
    required this.patients,
    required this.doctors,
    this.approvedDoctors,
    this.activeDoctors,
    this.inactiveDoctors,
    this.availableDoctors,
    this.busyDoctors,
    this.unavailableDoctors,
    required this.clinics,
    required this.totalReferrals,
    required this.pendingReferrals,
    required this.totalAppointments,
    required this.pendingAppointments,
    required this.completedAppointments,
    required this.cancelledAppointments,
    required this.activeCoordinators,
    required this.doctorsPendingVerification,
    required this.requestsAwaitingDoctor,
    required this.districts,
    required this.assignments,
    required this.scope,
    required this.fetchedAt,
  });

  static int _parseRequiredInt(Map<String, dynamic> map, String key) {
    final raw = map[key];
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    final parsed = int.tryParse((raw ?? '').toString().trim());
    if (parsed == null) {
      throw FormatException('Missing or invalid metric "$key" in dashboard-metrics response.');
    }
    return parsed;
  }

  static int? _parseOptionalInt(Map<String, dynamic> map, String key) {
    final raw = map[key];
    if (raw == null) return null;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw.toString().trim());
  }

  factory AdminWebMetricsSnapshot.fromApiResponse(Map<String, dynamic> payload) {
    final rawMetrics = payload['metrics'];
    if (rawMetrics is! Map) {
      throw const FormatException('Invalid dashboard-metrics response: missing "metrics" object.');
    }
    final m = Map<String, dynamic>.from(rawMetrics);
    final fetchedRaw = (payload['fetchedAt'] ?? '').toString().trim();
    final fetchedAt = DateTime.tryParse(fetchedRaw) ?? DateTime.now();

    return AdminWebMetricsSnapshot(
      patients: _parseRequiredInt(m, 'patients'),
      doctors: _parseRequiredInt(m, 'doctors'),
      approvedDoctors: _parseOptionalInt(m, 'approvedDoctors'),
      activeDoctors: _parseOptionalInt(m, 'activeDoctors'),
      inactiveDoctors: _parseOptionalInt(m, 'inactiveDoctors'),
      availableDoctors: _parseOptionalInt(m, 'availableDoctors'),
      busyDoctors: _parseOptionalInt(m, 'busyDoctors'),
      unavailableDoctors: _parseOptionalInt(m, 'unavailableDoctors'),
      clinics: _parseRequiredInt(m, 'clinics'),
      totalReferrals: _parseRequiredInt(m, 'totalReferrals'),
      pendingReferrals: _parseOptionalInt(m, 'pendingReferrals') ?? 0,
      totalAppointments: _parseRequiredInt(m, 'totalAppointments'),
      pendingAppointments: _parseOptionalInt(m, 'pendingAppointments') ?? 0,
      completedAppointments: _parseOptionalInt(m, 'completedAppointments') ?? 0,
      cancelledAppointments: _parseOptionalInt(m, 'cancelledAppointments') ?? 0,
      activeCoordinators: _parseOptionalInt(m, 'activeCoordinators'),
      doctorsPendingVerification: _parseRequiredInt(m, 'doctorsPendingVerification'),
      requestsAwaitingDoctor: _parseRequiredInt(m, 'requestsAwaitingDoctor'),
      districts: _parseOptionalInt(m, 'districts') ?? 0,
      assignments: _parseOptionalInt(m, 'assignments') ?? 0,
      scope: (payload['scope'] ?? 'main_admin').toString().trim(),
      fetchedAt: fetchedAt,
    );
  }
}

/// GS HEALTH — Dedicated Live Metrics Sync Service (Admin Web Portal ONLY)
///
/// Never imported by `lib/main.dart` or mobile application screens.
/// Guarantees:
/// - Authoritative server-side counts from `GET /api/v1/admin/dashboard-metrics`.
/// - Protected by `AdminWebSessionGuard` (automatic JWT hydration, single-flight
///   refresh on 401/expired-403, and clean `/login?expired=1` redirect if expired).
/// - Debounced & single-flight refresh so rapid Realtime events or tab switches
///   never spam duplicate API requests.
/// - Truthful loading & error states: never silently reports `0` when the API fails.
class AdminWebMetricsService extends ChangeNotifier {
  static final AdminWebMetricsService _instance = AdminWebMetricsService._internal();
  factory AdminWebMetricsService() => _instance;
  AdminWebMetricsService._internal();

  /// Injectable raw API fetcher for unit & widget testing.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function()? debugFetchMetricsOverride;

  AdminWebMetricsSnapshot? _snapshot;
  bool _isLoading = false;
  String? _errorMessage;
  DateTime? _lastSuccessAt;
  Future<AdminWebMetricsSnapshot?>? _inFlight;
  Timer? _debounceTimer;

  AdminWebMetricsSnapshot? get snapshot => _snapshot;
  bool get hasLoaded => _snapshot != null;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  DateTime? get lastSuccessAt => _lastSuccessAt;

  /// Clears cached metrics state (called on fresh Admin login, logout, or tests).
  void reset({bool notify = true}) {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _inFlight = null;
    _snapshot = null;
    _isLoading = false;
    _errorMessage = null;
    _lastSuccessAt = null;
    if (notify) notifyListeners();
  }

  /// Schedules a debounced live metrics refresh (coalesces bursts of Realtime events
  /// or rapid tab switches into a single authenticated request).
  void scheduleDebouncedRefresh({
    Duration delay = const Duration(milliseconds: 500),
    bool force = false,
  }) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay, () {
      unawaited(refreshMetrics(force: force));
    });
  }

  /// Fetches authoritative live metrics from Staging/configured backend.
  /// Single-flight deduplicated: concurrent callers share the in-flight request.
  Future<AdminWebMetricsSnapshot?> refreshMetrics({
    bool force = false,
    Duration minCacheAge = const Duration(seconds: 3),
  }) {
    if (_inFlight != null) {
      return _inFlight!;
    }
    if (!force &&
        _snapshot != null &&
        _lastSuccessAt != null &&
        DateTime.now().difference(_lastSuccessAt!) < minCacheAge) {
      return Future.value(_snapshot);
    }

    final future = _runRefresh(force: force);
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    });
    return future;
  }

  Future<AdminWebMetricsSnapshot?> _runRefresh({bool force = false}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await AdminWebSessionGuard().executeAuthenticatedCall(
        () => _fetchMetricsRaw(forceRefresh: force),
      );

      if (res['success'] == true) {
        final parsed = AdminWebMetricsSnapshot.fromApiResponse(res);
        _snapshot = parsed;
        _lastSuccessAt = DateTime.now();
        _errorMessage = null;
        _isLoading = false;
        notifyListeners();
        return parsed;
      }

      final msg = (res['message'] ?? 'Unable to load live dashboard metrics.').toString().trim();
      _errorMessage = msg.isNotEmpty
          ? msg
          : 'Unable to load live dashboard metrics. Please retry.';
      _isLoading = false;
      notifyListeners();
      return null;
    } catch (e) {
      _errorMessage = 'Failed to load live dashboard metrics: ${e.toString().replaceFirst('Exception: ', '')}';
      _isLoading = false;
      notifyListeners();
      return null;
    }
  }

  Future<Map<String, dynamic>> _fetchMetricsRaw({bool forceRefresh = false}) async {
    final override = debugFetchMetricsOverride;
    if (override != null) {
      return override();
    }

    final token = (ApiService().currentToken ?? SessionService().currentSession?.token ?? '').trim();
    if (token.isEmpty) {
      return {
        'success': false,
        'statusCode': 401,
        'code': 'UNAUTHORIZED',
        'message': 'Administrator authentication token is missing. Please sign in again.',
      };
    }

    final rawUri = Uri.parse(
      '${ApiConstants.baseUrl}/admin/dashboard-metrics${forceRefresh ? '?refresh=true' : ''}',
    );
    final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(rawUri);
    final reqHeaders = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
      'Cache-Control': 'no-cache, no-store',
      'Pragma': 'no-cache',
    };
    if (EdgeFunctionRouter.isEdgeFunctionsUri(uri)) {
      try {
        final anonKey = ApiConstants.supabaseAnonKey.trim();
        if (anonKey.isNotEmpty) reqHeaders['apikey'] = anonKey;
      } catch (_) {}
    }
    final response = await http.get(
      uri,
      headers: reqHeaders,
    ).timeout(const Duration(seconds: 35));

    Map<String, dynamic> decoded = const {};
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      }
    } catch (_) {
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Invalid response received from Admin metrics endpoint (HTTP ${response.statusCode}).',
      };
    }

    if (response.statusCode == 200 && decoded['success'] == true) {
      return decoded;
    }

    return {
      ...decoded,
      'success': false,
      'statusCode': response.statusCode,
      'message': (decoded['message'] ?? 'Failed to load dashboard metrics (HTTP ${response.statusCode}).').toString(),
    };
  }
}
