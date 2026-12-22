import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Manages the OS home-screen application icon notification badge for GS Health.
///
/// Synchronizes the exact unread notification count of the currently
/// authenticated user (Patient, Doctor/Dentist, Clinic, Admin, or Sub-Admin)
/// with the native Android launcher badge bridge and active OS notifications.
///
/// Strictly isolates badge counts per authenticated user and clears the badge
/// immediately on logout, account switch, or when all notifications are read.
class AppBadgeService {
  static final AppBadgeService _instance = AppBadgeService._internal();
  factory AppBadgeService() => _instance;
  AppBadgeService._internal();

  static const MethodChannel _channel =
      MethodChannel('com.example.dentaguru/app_badge');

  static const String _prefActiveUserId = 'gs_health_badge_active_user_id';
  static const String _prefActiveRole = 'gs_health_badge_active_role';
  static const String _prefActiveUserAliases = 'gs_health_badge_active_user_aliases';
  static const String _prefUnreadCount = 'gs_health_badge_unread_count';

  int _currentCount = 0;
  String _activeUserId = '';
  String _activeRole = '';
  final Set<String> _activeUserAliases = <String>{};
  final Set<String> _seenPushNotificationIds = <String>{};
  int? _lastAppliedNativeCount;
  bool _nativeCallbackRegistered = false;

  /// Registers a callback for native Android tray notification taps (e.g. silent badge summary).
  void registerNativeNotificationTapHandler(
    void Function(Map<String, dynamic> data) onTap,
  ) {
    if (kIsWeb || _nativeCallbackRegistered) return;
    _nativeCallbackRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNativeNotificationTap' && call.arguments is Map) {
        final raw = Map<String, dynamic>.from(call.arguments as Map);
        onTap(raw);
      }
    });
  }

  /// Fetches and clears any pending native notification launch intent (terminated launch).
  Future<Map<String, dynamic>?> consumePendingNativeNotificationIntent() async {
    if (kIsWeb) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'consumePendingNotificationIntent',
      );
      if (raw is Map && raw.isNotEmpty) {
        return Map<String, dynamic>.from(raw);
      }
    } catch (_) {}
    return null;
  }

  /// Optional test hook to intercept native badge updates deterministically.
  @visibleForTesting
  Future<void> Function(int count)? debugNativeUpdateOverride;

  /// Optional test hook to intercept OS notification tray cancellation.
  @visibleForTesting
  Future<void> Function()? debugCancelAllNotificationsOverride;

  int get currentCount => _currentCount;
  String get activeUserId => _activeUserId;
  String get activeRole => _activeRole;

  /// Formats an unread count using standard mobile badge conventions.
  static String formatBadgeCount(int count) {
    if (count <= 0) return '';
    if (count > 99) return '99+';
    return '$count';
  }

  /// Normalizes role names into canonical buckets for user/role isolation.
  static String normalizeRole(String? role) {
    final lower = (role ?? '').trim().toLowerCase();
    if (lower.isEmpty) return '';
    if (lower == 'dentist' || lower == 'doctor') return 'dentist';
    if (lower == 'clinic' ||
        lower == 'clinic_admin' ||
        lower == 'clinic_manager' ||
        lower == 'clinicmanager') {
      return 'clinic';
    }
    if (lower == 'sub-admin' ||
        lower == 'subadmin' ||
        lower == 'sub_admin' ||
        lower.contains('coordinator')) {
      return 'sub-admin';
    }
    if (lower.contains('admin')) return 'admin';
    if (lower == 'patient') return 'patient';
    return lower;
  }

  /// Parses an unread/badge integer from an FCM data payload when provided.
  static int? parseBadgeCountFromPayload(Map<String, dynamic> data) {
    for (final key in const [
      'unreadCount',
      'unread_count',
      'badge',
      'badgeCount',
      'badge_count',
      'notificationCount',
      'notification_count',
    ]) {
      final raw = data[key];
      if (raw == null) continue;
      final parsed = int.tryParse(raw.toString().trim());
      if (parsed != null && parsed >= 0) return parsed;
    }
    return null;
  }

  /// Registers the currently authenticated account for badge isolation.
  /// If a different user or role was previously active, clears the old badge
  /// immediately so counts never bleed across accounts.
  Future<void> setActiveUser({
    required String userId,
    required String role,
    Iterable<String>? aliasUserIds,
  }) async {
    final cleanUserId = userId.trim();
    final cleanRole = normalizeRole(role);
    final cleanAliases = <String>{
      if (aliasUserIds != null)
        for (final raw in aliasUserIds)
          if (raw.trim().isNotEmpty && raw.trim() != cleanUserId) raw.trim(),
    };

    if (cleanUserId.isEmpty && cleanRole.isEmpty) {
      await clearBadge(clearActiveUser: true);
      return;
    }

    final isSameByAlias = cleanUserId.isNotEmpty &&
        (_activeUserAliases.contains(cleanUserId) ||
            (_activeUserId.isNotEmpty && cleanAliases.contains(_activeUserId)));

    final switchedAccount =
        (_activeUserId.isNotEmpty &&
            cleanUserId.isNotEmpty &&
            _activeUserId != cleanUserId &&
            !isSameByAlias) ||
        (_activeRole.isNotEmpty &&
            cleanRole.isNotEmpty &&
            _activeRole != cleanRole);

    if (switchedAccount) {
      _activeUserAliases.clear();
      await clearBadge(clearActiveUser: false);
    }

    _activeUserId = cleanUserId;
    _activeRole = cleanRole;
    if (cleanAliases.isNotEmpty) {
      _activeUserAliases.addAll(cleanAliases);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefActiveUserId, _activeUserId);
      await prefs.setString(_prefActiveRole, _activeRole);
      await prefs.setStringList(_prefActiveUserAliases, _activeUserAliases.toList());
      if (switchedAccount) {
        await prefs.setInt(_prefUnreadCount, 0);
      }
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. unit tests)
    }
  }

  /// Registers a secondary entity ID belonging to the currently active account
  /// (e.g. `dentists.id` for a logged-in Doctor or `clinics.id` for a Clinic)
  /// so badge updates and FCM pushes keyed by entity ID are never dropped.
  Future<void> addActiveUserAlias(String aliasUserId) async {
    final clean = aliasUserId.trim();
    if (clean.isEmpty || clean == _activeUserId) return;
    if (_activeUserId.isEmpty && _activeRole.isEmpty) return;
    final added = _activeUserAliases.add(clean);
    if (!added) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefActiveUserAliases, _activeUserAliases.toList());
    } catch (_) {}
  }

  bool _matchesActiveUserId(String incomingUserId) {
    if (incomingUserId.isEmpty) return true;
    if (_activeUserId.isEmpty) return true;
    if (incomingUserId == _activeUserId) return true;
    return _activeUserAliases.contains(incomingUserId);
  }

  /// Updates the app icon badge count for the currently authenticated user.
  ///
  /// When [userId] or [role] is provided and does not match the active user,
  /// the update is ignored so cross-account counts are never mixed.
  Future<void> updateBadgeCount(
    int count, {
    String? userId,
    String? role,
    bool force = false,
  }) async {
    final safeCount = count < 0 ? 0 : count;
    final incomingUserId = (userId ?? '').trim();
    final incomingRole = normalizeRole(role);

    // Adopt active user metadata if not yet initialized in memory
    if (_activeUserId.isEmpty && incomingUserId.isNotEmpty) {
      _activeUserId = incomingUserId;
    }
    if (_activeRole.isEmpty && incomingRole.isNotEmpty) {
      _activeRole = incomingRole;
    }

    // Strict role/account isolation guard
    if (incomingRole.isNotEmpty &&
        _activeRole.isNotEmpty &&
        incomingRole != _activeRole) {
      return;
    }
    if (incomingUserId.isNotEmpty &&
        _activeUserId.isNotEmpty &&
        _activeRole != 'admin' &&
        _activeRole != 'sub-admin' &&
        !_matchesActiveUserId(incomingUserId)) {
      return;
    }

    // Unauthenticated users must never display a non-zero notification badge
    if (safeCount > 0 && _activeUserId.isEmpty && _activeRole.isEmpty) {
      return;
    }

    _currentCount = safeCount;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefUnreadCount, safeCount);
    } catch (_) {}

    if (!force && _lastAppliedNativeCount == safeCount) {
      return;
    }
    _lastAppliedNativeCount = safeCount;

    await _applyToPlatform(safeCount);
    if (safeCount == 0) {
      await _cancelAllOsNotifications();
    }
  }

  /// Removes the app icon badge (count = 0) and cancels active OS notifications.
  Future<void> clearBadge({bool clearActiveUser = false}) async {
    _currentCount = 0;
    _lastAppliedNativeCount = 0;

    if (clearActiveUser) {
      _activeUserId = '';
      _activeRole = '';
      _activeUserAliases.clear();
      _seenPushNotificationIds.clear();
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefUnreadCount, 0);
      if (clearActiveUser) {
        await prefs.remove(_prefActiveUserId);
        await prefs.remove(_prefActiveRole);
        await prefs.remove(_prefActiveUserAliases);
      }
    } catch (_) {}

    await _applyToPlatform(0);
    await _cancelAllOsNotifications();
  }

  /// Computes the badge count when an FCM push arrives in foreground.
  /// Uses the server-supplied unread count when available; otherwise increments
  /// the active user's current unread count by 1.
  Future<int> handleForegroundPushBadge(
    Map<String, dynamic> data, {
    String? activeUserIdOverride,
    String? activeRoleOverride,
  }) async {
    final effUserId = (activeUserIdOverride ?? _activeUserId).trim();
    final effRole = normalizeRole(activeRoleOverride ?? _activeRole);

    if (effUserId.isEmpty && effRole.isEmpty) {
      return 0;
    }

    if (!_payloadMatchesActiveUser(data, effUserId, effRole)) {
      return _currentCount;
    }

    final pushId = (data['notificationId'] ?? data['notification_id'] ?? '')
        .toString()
        .trim();
    final payloadCount = parseBadgeCountFromPayload(data);
    final int nextCount;
    if (payloadCount != null && payloadCount > 0) {
      if (pushId.isNotEmpty) _seenPushNotificationIds.add(pushId);
      nextCount = payloadCount;
    } else if (pushId.isNotEmpty && _seenPushNotificationIds.contains(pushId)) {
      // Prevent duplicate count increment if the same push notification arrives twice
      nextCount = _currentCount;
    } else {
      if (pushId.isNotEmpty) {
        if (_seenPushNotificationIds.length > 200) {
          _seenPushNotificationIds.clear();
        }
        _seenPushNotificationIds.add(pushId);
      }
      nextCount = _currentCount + 1;
    }
    await updateBadgeCount(nextCount, userId: effUserId, role: effRole, force: true);
    return _currentCount;
  }

  /// Updates persisted and launcher badge state when an FCM push arrives while
  /// the app is backgrounded or terminated.
  Future<int> handleBackgroundPushBadge(Map<String, dynamic> data) async {
    String storedUserId = _activeUserId;
    String storedRole = _activeRole;
    int storedCount = _currentCount;
    final storedAliases = Set<String>.from(_activeUserAliases);

    try {
      final prefs = await SharedPreferences.getInstance();
      storedUserId = (prefs.getString(_prefActiveUserId) ?? storedUserId).trim();
      storedRole = normalizeRole(prefs.getString(_prefActiveRole) ?? storedRole);
      storedCount = prefs.getInt(_prefUnreadCount) ?? storedCount;
      final savedAliases = prefs.getStringList(_prefActiveUserAliases);
      if (savedAliases != null) {
        storedAliases.addAll(savedAliases.map((e) => e.trim()).where((e) => e.isNotEmpty));
      }
    } catch (_) {}

    if (storedUserId.isEmpty && storedRole.isEmpty) {
      return 0;
    }

    if (!_payloadMatchesActiveUser(
      data,
      storedUserId,
      storedRole,
      aliases: storedAliases,
    )) {
      return storedCount;
    }

    final payloadCount = parseBadgeCountFromPayload(data);
    final nextCount =
        (payloadCount != null && payloadCount > 0) ? payloadCount : (storedCount + 1);

    _activeUserId = storedUserId;
    _activeRole = storedRole;
    _currentCount = nextCount;
    _lastAppliedNativeCount = nextCount;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefUnreadCount, nextCount);
    } catch (_) {}

    await _applyToPlatform(nextCount);
    return nextCount;
  }

  /// Queries native Android badge and notification permission status.
  Future<Map<String, dynamic>> getNativeBadgeStatus() async {
    if (kIsWeb) {
      return const {'supported': false, 'platform': 'web'};
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>('getBadgeStatus');
      if (raw is Map) {
        return Map<String, dynamic>.from(raw);
      }
    } catch (_) {}
    return {'lastCount': _currentCount};
  }

  bool _payloadMatchesActiveUser(
    Map<String, dynamic> data,
    String activeUserId,
    String activeRole, {
    Set<String>? aliases,
  }) {
    final targetRole = normalizeRole(
      (data['recipientRole'] ?? data['recipient_role'] ?? data['role'])?.toString(),
    );
    if (targetRole.isNotEmpty &&
        targetRole != 'all' &&
        activeRole.isNotEmpty &&
        targetRole != activeRole) {
      // Allow admin/sub-admin bucket match
      final bothAdmin = (targetRole == 'admin' || targetRole == 'sub-admin') &&
          (activeRole == 'admin' || activeRole == 'sub-admin');
      if (!bothAdmin) return false;
    }

    final targetUserId =
        (data['recipientId'] ?? data['recipient_id'] ?? data['userId'] ?? data['user_id'] ?? '')
            .toString()
            .trim();
    if (targetUserId.isEmpty) return true;
    final upper = targetUserId.toUpperCase();
    if (upper == 'ALL_ADMINS' &&
        (activeRole == 'admin' || activeRole == 'sub-admin')) {
      return true;
    }
    if (upper == 'ALL_CLINICS' && activeRole == 'clinic') {
      return true;
    }
    if (upper == 'ALL' && activeRole != 'patient') {
      return true;
    }
    if (activeUserId.isEmpty) return false;
    if (targetUserId == activeUserId) return true;
    final effectiveAliases = aliases ?? _activeUserAliases;
    return effectiveAliases.contains(targetUserId);
  }

  Future<void> _applyToPlatform(int count) async {
    if (debugNativeUpdateOverride != null) {
      await debugNativeUpdateOverride!(count);
      return;
    }
    if (kIsWeb) return;
    try {
      if (count <= 0) {
        await _channel.invokeMethod('clearBadge');
      } else {
        await _channel.invokeMethod('updateBadgeCount', {'count': count});
      }
    } on MissingPluginException {
      // Safe no-op in headless unit tests or non-Android platforms
    } catch (e) {
      debugPrint('⚠️ AppBadgeService native update notice: $e');
    }
  }

  Future<void> _cancelAllOsNotifications() async {
    if (debugCancelAllNotificationsOverride != null) {
      await debugCancelAllNotificationsOverride!();
      return;
    }
    if (kIsWeb) return;
    try {
      await FlutterLocalNotificationsPlugin().cancelAll();
    } catch (_) {
      // Safe no-op in tests or unsupported platforms
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _currentCount = 0;
    _activeUserId = '';
    _activeRole = '';
    _activeUserAliases.clear();
    _seenPushNotificationIds.clear();
    _lastAppliedNativeCount = null;
    _nativeCallbackRegistered = false;
    debugNativeUpdateOverride = null;
    debugCancelAllNotificationsOverride = null;
  }
}
