import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/patient_locale_service.dart';
import '../models/user_session.dart';
import 'api_service.dart';
import 'app_badge_service.dart';
import 'cross_tab_session_sync.dart';
import 'firebase_service.dart';
import 'patient_problem_service.dart';
import 'supabase_service.dart';

/// Outcome classification for `SessionService.refreshAccessTokenIfNeeded()` so
/// callers can distinguish permanent revocation/expiry from transient network errors.
enum AuthRefreshOutcome {
  notNeeded,
  succeeded,
  permanentlyInvalid,
  transientFailure,
  noSession,
  noRefreshToken,
}

/// Central Service managing secure persistent authentication sessions across the DentaGuru application.
class SessionService {
  static final SessionService _instance = SessionService._internal();
  factory SessionService() => _instance;
  SessionService._internal();

  static const String _sessionKey = 'dentaguru_secure_auth_session';
  static const String _tokenKey = 'dentaguru_secure_auth_token';
  static const String _refreshTokenKey = 'dentaguru_secure_refresh_token';
  static const String _roleKey = 'dentaguru_secure_user_role';
  static const String _userIdKey = 'dentaguru_secure_user_id';
  static const String _deviceIdKey = 'dentaguru_secure_device_id';

  String? _cachedDeviceId;

  /// Returns a stable per-install device identifier persisted in FlutterSecureStorage.
  /// Never cleared on logout so the same device keeps a consistent identity across logins.
  Future<String> getOrCreateDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.trim().isNotEmpty) {
      return _cachedDeviceId!;
    }
    try {
      final existing = await _secureStorage.read(key: _deviceIdKey);
      if (existing != null && existing.trim().isNotEmpty) {
        _cachedDeviceId = existing.trim();
        return _cachedDeviceId!;
      }
    } catch (_) {}

    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    final generated = 'dev_${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
    _cachedDeviceId = generated;
    try {
      await _secureStorage.write(key: _deviceIdKey, value: generated);
    } catch (_) {}
    return generated;
  }

  /// Collects safe, non-sensitive device metadata for multi-device session display.
  Future<Map<String, String>> getDeviceMetadata() async {
    final deviceId = await getOrCreateDeviceId();
    String platform;
    String deviceType;
    String deviceName;

    if (kIsWeb) {
      platform = 'web';
      deviceType = 'web';
      switch (defaultTargetPlatform) {
        case TargetPlatform.android:
          deviceName = 'Web Browser on Android';
          break;
        case TargetPlatform.iOS:
          deviceName = 'Web Browser on iOS';
          break;
        case TargetPlatform.macOS:
          deviceName = 'Web Browser on macOS';
          break;
        case TargetPlatform.windows:
          deviceName = 'Web Browser on Windows';
          break;
        case TargetPlatform.linux:
          deviceName = 'Web Browser on Linux';
          break;
        default:
          deviceName = 'Web Browser';
      }
    } else {
      switch (defaultTargetPlatform) {
        case TargetPlatform.android:
          platform = 'android';
          deviceType = 'mobile';
          deviceName = 'Android Device';
          break;
        case TargetPlatform.iOS:
          platform = 'ios';
          deviceType = 'mobile';
          deviceName = 'iOS Device';
          break;
        case TargetPlatform.windows:
          platform = 'windows';
          deviceType = 'desktop';
          deviceName = 'Windows Desktop';
          break;
        case TargetPlatform.macOS:
          platform = 'macos';
          deviceType = 'desktop';
          deviceName = 'macOS Desktop';
          break;
        case TargetPlatform.linux:
          platform = 'linux';
          deviceType = 'desktop';
          deviceName = 'Linux Desktop';
          break;
        default:
          platform = 'unknown';
          deviceType = 'unknown';
          deviceName = 'GS Health Device';
      }
    }

    return {
      'deviceId': deviceId,
      'deviceName': deviceName,
      'deviceType': deviceType,
      'platform': platform,
    };
  }

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  UserSession? _cachedSession;
  Future<UserSession?>? _restoreInFlight;
  Future<UserSession?>? _refreshInFlight;
  Future<UserSession?>? _reloadInFlight;
  Future<void>? _revocationInFlight;
  StreamSubscription<CrossTabSessionEvent>? _crossTabSubscription;
  AuthRefreshOutcome _lastRefreshOutcome = AuthRefreshOutcome.notNeeded;
  int? _lastRefreshStatusCode;
  String? _lastRefreshErrorCode;
  String? _lastRefreshErrorMessage;

  AuthRefreshOutcome get lastRefreshOutcome => _lastRefreshOutcome;
  int? get lastRefreshStatusCode => _lastRefreshStatusCode;
  String? get lastRefreshErrorCode => _lastRefreshErrorCode;
  String? get lastRefreshErrorMessage => _lastRefreshErrorMessage;

  /// Emits cross-tab session lifecycle notifications (saved/refreshed/cleared)
  /// without ever carrying tokens or secrets.
  final ValueNotifier<CrossTabSessionEvent?> crossTabSessionEvent =
      ValueNotifier<CrossTabSessionEvent?>(null);

  /// Emits a non-null message whenever the current device's session is remotely
  /// revoked (`401 SESSION_REVOKED` / `SESSION_EXPIRED`) so active screens can
  /// redirect immediately to `/login`.
  final ValueNotifier<String?> remoteRevocationMessage = ValueNotifier<String?>(null);

  /// Binds listener for cross-tab storage/BroadcastChannel notifications (idempotent).
  void ensureCrossTabSyncInitialized() {
    _crossTabSubscription ??=
        CrossTabSessionSync().onExternalSessionEvent.listen((event) {
      unawaited(_handleExternalCrossTabEvent(event));
    });
  }

  Future<void> _handleExternalCrossTabEvent(CrossTabSessionEvent event) async {
    CrossTabSessionSync().consumeNeedsStorageReload();
    if (event.type == CrossTabSessionEventType.sessionCleared) {
      final stillStored = await _readStoredSessionDirect();
      if (stillStored == null || stillStored.isExpired) {
        _clearInMemorySessionCacheOnly();
        crossTabSessionEvent.value = event;
        return;
      }
      await reloadSessionFromStorage();
      crossTabSessionEvent.value = event;
      return;
    }
    await reloadSessionFromStorage();
    crossTabSessionEvent.value = event;
  }

  void _clearInMemorySessionCacheOnly() {
    _cachedSession = null;
    ApiService().clearAuthToken();
    try {
      SupabaseService().clearRealtimeAuth();
    } catch (_) {}
    try {
      PatientProblemService().clearSubAdminSession();
      PatientProblemService().clearDoctorSessionCache();
      PatientProblemService().clearClinicSessionCache();
    } catch (_) {}
  }

  Future<void> handleRemoteSessionRevocation({String? message}) {
    if (_revocationInFlight != null) return _revocationInFlight!;
    final future = () async {
      await clearSession(notifyBackend: false);
      remoteRevocationMessage.value = (message != null && message.trim().isNotEmpty)
          ? message.trim()
          : 'This device was signed out remotely. Please sign in again.';
    }();
    _revocationInFlight = future;
    future.whenComplete(() {
      if (identical(_revocationInFlight, future)) {
        _revocationInFlight = null;
      }
    });
    return future;
  }

  void acknowledgeRemoteRevocation() {
    remoteRevocationMessage.value = null;
  }

  /// Get current in-memory cached session
  UserSession? get currentSession => _cachedSession;

  bool get isCurrentSessionAdminOrSubAdmin => _cachedSession?.isAdminOrSubAdmin == true;

  /// Clears only the in-memory cached session so tests can simulate cold app restarts
  /// while preserving persistent FlutterSecureStorage credentials.
  @visibleForTesting
  void resetInMemoryCacheForTest() {
    _cachedSession = null;
    _restoreInFlight = null;
    _refreshInFlight = null;
    _reloadInFlight = null;
    _revocationInFlight = null;
    _crossTabSubscription?.cancel();
    _crossTabSubscription = null;
    _lastRefreshOutcome = AuthRefreshOutcome.notNeeded;
    _lastRefreshStatusCode = null;
    _lastRefreshErrorCode = null;
    _lastRefreshErrorMessage = null;
    remoteRevocationMessage.value = null;
    crossTabSessionEvent.value = null;
  }

  /// Save an authenticated user session securely
  Future<UserSession> saveSession({
    required String token,
    String? refreshToken,
    String? sessionId,
    required String role,
    required String userId,
    String? email,
    String? phone,
    String? name,
    String? realtimeToken,
    DateTime? realtimeTokenExpiresAt,
    Map<String, dynamic>? metadata,
    Duration validDuration = const Duration(days: 30),
  }) async {
    final now = DateTime.now();
    final effectiveRefreshToken = (refreshToken ?? '').trim().isNotEmpty
        ? refreshToken!.trim()
        : (_cachedSession?.userId == userId ? _cachedSession?.refreshToken : null);
    final effectiveSessionId = (sessionId ?? '').trim().isNotEmpty
        ? sessionId!.trim()
        : (_cachedSession?.userId == userId ? _cachedSession?.sessionId : null);
    final session = UserSession(
      token: token,
      refreshToken: effectiveRefreshToken,
      sessionId: effectiveSessionId,
      userId: userId,
      role: role,
      email: email,
      phone: phone,
      name: name,
      createdAt: now,
      expiresAt: now.add(validDuration),
      realtimeToken: realtimeToken,
      realtimeTokenExpiresAt: realtimeTokenExpiresAt,
      metadata: metadata ?? {},
    );

    final previousSession = _cachedSession;
    final switchingUserOrRole = previousSession != null &&
        (previousSession.userId.trim() != userId.trim() ||
            previousSession.role.trim().toLowerCase() != role.trim().toLowerCase());
    if (switchingUserOrRole) {
      try {
        await PatientProblemService().clearAllAccountCaches();
      } catch (_) {}
    }

    _cachedSession = session;
    ApiService().setAuthToken(token);
    unawaited(
      AppBadgeService().setActiveUser(
        userId: userId,
        role: role,
        aliasUserIds: _extractBadgeAliases(session),
      ),
    );

    try {
      final serialized = session.serialize();
      await _secureStorage.write(key: _sessionKey, value: serialized);
      await _secureStorage.write(key: _tokenKey, value: token);
      if (effectiveRefreshToken != null && effectiveRefreshToken.isNotEmpty) {
        await _secureStorage.write(key: _refreshTokenKey, value: effectiveRefreshToken);
      }
      await _secureStorage.write(key: _roleKey, value: role);
      await _secureStorage.write(key: _userIdKey, value: userId);
      ensureCrossTabSyncInitialized();
      CrossTabSessionSync().publishSessionEvent(
        type: CrossTabSessionEventType.sessionSaved,
        userId: userId,
      );

      // Also backup non-sensitive metadata to SharedPreferences for fast offline bootstrap
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('dentaguru_last_active_role', role);
      if (email != null && email.isNotEmpty) {
        await prefs.setString('dentaguru_last_active_email', email);
      }
      if (phone != null && phone.isNotEmpty) {
        await prefs.setString('dentaguru_last_active_phone', phone);
      }

      debugPrint('🔒 Secure session saved for $role (${email ?? phone ?? userId}). Valid for ${validDuration.inDays} days.');
    } catch (e) {
      debugPrint('⚠️ Error saving secure session to storage: $e');
    }

    await bindRealtimeSession(session);
    unawaited(FirebaseService.syncFcmTokenAfterLogin(authToken: token));

    return _cachedSession ?? session;
  }

  /// Ensures Supabase Realtime is authenticated with a valid short-lived JWT (`sub = public.users.id`)
  /// and automatically refreshes the Realtime token before expiration.
  Future<bool> bindRealtimeSession([UserSession? sessionOverride]) async {
    final active = sessionOverride ?? _cachedSession;
    if (active == null || active.token.trim().isEmpty) return false;

    // Sub-Admin / Coordinator accounts are intentionally disallowed from minting
    // Supabase Realtime JWTs by auth v15 (403); return early cleanly without firing 403s.
    final roleLower = active.role.trim().toLowerCase();
    if (roleLower == 'sub-admin' ||
        roleLower == 'subadmin' ||
        roleLower == 'sub_admin' ||
        roleLower == 'coordinator' ||
        roleLower == 'district_coordinator') {
      try {
        SupabaseService().clearRealtimeAuth();
      } catch (_) {}
      return false;
    }

    Future<({String token, DateTime? expiresAt})?> refreshCallback() async {
      final res = await ApiService().fetchRealtimeToken();
      if (res['success'] == true && res['realtimeToken'] != null) {
        final newRt = res['realtimeToken'].toString().trim();
        final newExp = res['realtimeTokenExpiresAt'] != null
            ? DateTime.tryParse(res['realtimeTokenExpiresAt'].toString())
            : null;
        if (newRt.isNotEmpty && _cachedSession != null) {
          _cachedSession = _cachedSession!.copyWith(
            realtimeToken: newRt,
            realtimeTokenExpiresAt: newExp,
          );
          try {
            await _secureStorage.write(key: _sessionKey, value: _cachedSession!.serialize());
          } catch (_) {}
          return (token: newRt, expiresAt: newExp);
        }
      }
      return null;
    }

    if (active.hasValidRealtimeToken()) {
      return SupabaseService().authenticateRealtime(
        realtimeToken: active.realtimeToken!,
        expiresAt: active.realtimeTokenExpiresAt,
        onRefreshRequired: refreshCallback,
      );
    }

    // If Supabase is initialized (or test override is installed) and token is missing/expired, fetch fresh Realtime JWT
    if (SupabaseService.isInitialized || ApiService.hasRealtimeTokenOverride) {
      final fetched = await refreshCallback();
      if (fetched != null) {
        return SupabaseService().authenticateRealtime(
          realtimeToken: fetched.token,
          expiresAt: fetched.expiresAt,
          onRefreshRequired: refreshCallback,
        );
      }
    }

    return false;
  }

  /// Reads encrypted `FlutterSecureStorage` directly, bypassing [_cachedSession].
  Future<UserSession?> _readStoredSessionDirect() async {
    try {
      final rawJson = await _secureStorage.read(key: _sessionKey);
      final session = UserSession.deserialize(rawJson);
      if (session == null) return null;

      String? storedRefresh = session.refreshToken;
      if (storedRefresh == null || storedRefresh.trim().isEmpty) {
        try {
          storedRefresh = await _secureStorage.read(key: _refreshTokenKey);
        } catch (_) {}
      }
      if (storedRefresh != null &&
          storedRefresh.trim().isNotEmpty &&
          storedRefresh != session.refreshToken) {
        return session.copyWith(refreshToken: storedRefresh.trim());
      }
      return session;
    } on PlatformException catch (e) {
      debugPrint('⚠️ Secure storage decryption error, clearing corrupted session: $e');
      try {
        await _secureStorage.delete(key: _sessionKey);
        await _secureStorage.delete(key: _tokenKey);
      } catch (_) {}
      return null;
    } catch (e) {
      debugPrint('⚠️ Error reading secure session: $e');
      return null;
    }
  }

  /// Reloads the latest session from encrypted persistent storage so sibling browser
  /// tabs immediately adopt access/refresh tokens rotated in another tab.
  Future<UserSession?> reloadSessionFromStorage({
    bool clearCacheWhenMissing = true,
  }) {
    ensureCrossTabSyncInitialized();
    if (_reloadInFlight != null) return _reloadInFlight!;
    final future = () async {
      CrossTabSessionSync().consumeNeedsStorageReload();
      final previous = _cachedSession;
      final stored = await _readStoredSessionDirect();

      if (stored == null) {
        if (clearCacheWhenMissing && previous != null) {
          _clearInMemorySessionCacheOnly();
        }
        return null;
      }

      if (stored.isExpired) {
        debugPrint('⌛ Stored session has expired (${stored.expiresAt}). Clearing...');
        await clearSession(notifyBackend: false);
        return null;
      }

      final switchingUserOrRole = previous != null &&
          (previous.userId.trim() != stored.userId.trim() ||
              previous.role.trim().toLowerCase() != stored.role.trim().toLowerCase());
      if (switchingUserOrRole) {
        try {
          PatientProblemService().clearSubAdminSession();
          PatientProblemService().clearDoctorSessionCache();
          PatientProblemService().clearClinicSessionCache();
        } catch (_) {}
      }

      _cachedSession = stored;
      ApiService().setAuthToken(stored.token);
      if (switchingUserOrRole) {
        final normRole = stored.role.trim().toLowerCase();
        if (normRole.contains('sub-admin') ||
            normRole.contains('subadmin') ||
            normRole.contains('sub_admin') ||
            normRole.contains('coordinator')) {
          final meta = stored.metadata;
          final perms = meta['permissions'] is List
              ? List<String>.from((meta['permissions'] as List).map((e) => e.toString()))
              : <String>[];
          final districts = meta['assignedDistricts'] ?? meta['districts'] ?? meta['districtIds'];
          PatientProblemService().setSubAdminSession(
            id: stored.userId,
            name: stored.name ?? 'Coordinator',
            email: stored.email ?? '',
            phone: stored.phone ?? '',
            permissions: perms,
            assignedDistricts: districts is List ? districts : null,
            status: meta['status']?.toString() ?? 'ACTIVE',
          );
        } else if (normRole.contains('admin')) {
          PatientProblemService().clearSubAdminSession();
          PatientProblemService().setAdminMode(true);
        }
      }
      unawaited(
        AppBadgeService().setActiveUser(
          userId: stored.userId,
          role: stored.role,
          aliasUserIds: _extractBadgeAliases(stored),
        ),
      );
      return stored;
    }();
    _reloadInFlight = future;
    future.whenComplete(() {
      if (identical(_reloadInFlight, future)) {
        _reloadInFlight = null;
      }
    });
    return future;
  }

  /// Retrieve the current session from secure storage
  Future<UserSession?> getSession() async {
    ensureCrossTabSyncInitialized();
    if (CrossTabSessionSync().needsStorageReload) {
      return reloadSessionFromStorage();
    }
    if (_cachedSession != null) {
      if (_cachedSession!.isExpired) {
        debugPrint('⌛ Cached session expired. Clearing session...');
        await clearSession();
        return null;
      }
      return _cachedSession;
    }

    final hydrated = await _readStoredSessionDirect();
    if (hydrated != null) {
      if (hydrated.isExpired) {
        debugPrint('⌛ Stored session has expired (${hydrated.expiresAt}). Requiring fresh login.');
        await clearSession();
        return null;
      }
      _cachedSession = hydrated;
      ApiService().setAuthToken(hydrated.token);
      unawaited(
        AppBadgeService().setActiveUser(
          userId: hydrated.userId,
          role: hydrated.role,
          aliasUserIds: _extractBadgeAliases(hydrated),
        ),
      );
      return hydrated;
    }

    return null;
  }

  /// Returns true if a valid, unexpired user session exists
  Future<bool> hasValidSession() async {
    final session = await getSession();
    return session != null && !session.isExpired && session.token.isNotEmpty;
  }

  /// Returns active authentication token
  Future<String?> getAuthToken() async {
    final session = await getSession();
    if (session != null) return session.token;
    try {
      return await _secureStorage.read(key: _tokenKey);
    } catch (_) {
      return null;
    }
  }

  /// Refreshes the JWT access token using the stored refresh token (or active Supabase session)
  /// without unnecessarily clearing a valid admin/user session on transient network failure.
  /// Coordinates across browser tabs so concurrent/waiting tabs reuse sibling-rotated tokens
  /// instead of replaying an already-rotated refresh token.
  Future<UserSession?> refreshAccessTokenIfNeeded({bool force = false}) {
    ensureCrossTabSyncInitialized();
    if (_refreshInFlight != null) return _refreshInFlight!;
    final future = () async {
      final preLockSession = await getSession();
      if (preLockSession == null && !kIsWeb && !CrossTabSessionSync().needsStorageReload) {
        _lastRefreshOutcome = AuthRefreshOutcome.noSession;
        _lastRefreshStatusCode = 401;
        _lastRefreshErrorCode = 'NO_SESSION';
        _lastRefreshErrorMessage = 'No active session found.';
        return null;
      }
      final preLockToken = (preLockSession?.token ?? '').trim();
      final preLockRefreshToken = (preLockSession?.refreshToken ?? '').trim();

      return CrossTabSessionSync().runWithRefreshLock(() async {
        // Always check persistent storage under the lock so sibling tabs/processes
        // adopt rotated tokens and avoid duplicate /auth/refresh calls. On mobile
        // (!kIsWeb) when no cross-tab invalidation occurred, keep the valid
        // in-memory session if storage transiently returns null (e.g. Keystore glitch
        // or MissingPluginException in unit tests).
        final shouldClearOnMissing =
            kIsWeb || CrossTabSessionSync().needsStorageReload;
        final reloaded = await reloadSessionFromStorage(
          clearCacheWhenMissing: shouldClearOnMissing,
        );
        final latestStored =
            reloaded ?? (!shouldClearOnMissing ? preLockSession : null);
        if (latestStored != null && !latestStored.isExpired) {
          final latestToken = latestStored.token.trim();
          final latestRt = (latestStored.refreshToken ?? '').trim();
          final bool rotatedBySiblingTab =
              (preLockToken.isNotEmpty && latestToken != preLockToken) ||
                  (preLockRefreshToken.isNotEmpty &&
                      latestRt.isNotEmpty &&
                      latestRt != preLockRefreshToken);
          if (rotatedBySiblingTab &&
              !latestStored.isAccessTokenExpiringSoon(
                minRemaining: const Duration(seconds: 30),
              )) {
            _lastRefreshOutcome = AuthRefreshOutcome.succeeded;
            _lastRefreshStatusCode = 200;
            _lastRefreshErrorCode = null;
            _lastRefreshErrorMessage = null;
            ApiService().setAuthToken(latestToken);
            return latestStored;
          }
        }
        return _runRefreshAccessTokenIfNeeded(
          force: force,
          preloadedSession: latestStored,
        );
      });
    }();
    _refreshInFlight = future;
    future.whenComplete(() {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    });
    return future;
  }

  Future<UserSession?> _runRefreshAccessTokenIfNeeded({
    bool force = false,
    UserSession? preloadedSession,
  }) async {
    final session = preloadedSession ?? await getSession();
    if (session == null) {
      _lastRefreshOutcome = AuthRefreshOutcome.noSession;
      _lastRefreshStatusCode = 401;
      _lastRefreshErrorCode = 'NO_SESSION';
      _lastRefreshErrorMessage = 'No active session found.';
      return null;
    }

    final needsRefresh = force || session.isAccessTokenExpiringSoon();
    if (!needsRefresh) {
      _lastRefreshOutcome = AuthRefreshOutcome.notNeeded;
      _lastRefreshStatusCode = null;
      _lastRefreshErrorCode = null;
      _lastRefreshErrorMessage = null;
      ApiService().setAuthToken(session.token);
      return session;
    }

    final rt = (session.refreshToken ?? '').trim();
    if (rt.isNotEmpty) {
      try {
        final res = await ApiService().refreshAuthToken(rt);
        if (res['success'] == true && (res['accessToken']?.toString().trim().isNotEmpty == true)) {
          final newAccess = res['accessToken'].toString().trim();
          final newRefresh = (res['refreshToken']?.toString().trim().isNotEmpty == true)
              ? res['refreshToken'].toString().trim()
              : rt;
          final newRtToken = res['realtimeToken']?.toString().trim();
          final newRtExp = res['realtimeTokenExpiresAt'] != null
              ? DateTime.tryParse(res['realtimeTokenExpiresAt'].toString())
              : session.realtimeTokenExpiresAt;
          final newSessionId = (res['sessionId']?.toString().trim().isNotEmpty == true)
              ? res['sessionId'].toString().trim()
              : session.sessionId;
          final updated = session.copyWith(
            token: newAccess,
            refreshToken: newRefresh,
            sessionId: newSessionId,
            expiresAt: DateTime.now().add(const Duration(days: 30)),
            realtimeToken: (newRtToken != null && newRtToken.isNotEmpty) ? newRtToken : session.realtimeToken,
            realtimeTokenExpiresAt: newRtExp,
          );
          _cachedSession = updated;
          _lastRefreshOutcome = AuthRefreshOutcome.succeeded;
          _lastRefreshStatusCode = 200;
          _lastRefreshErrorCode = null;
          _lastRefreshErrorMessage = null;
          ApiService().setAuthToken(newAccess);
          try {
            await _secureStorage.write(key: _sessionKey, value: updated.serialize());
            await _secureStorage.write(key: _tokenKey, value: newAccess);
            await _secureStorage.write(key: _refreshTokenKey, value: newRefresh);
            CrossTabSessionSync().publishSessionEvent(
              type: CrossTabSessionEventType.sessionRefreshed,
              userId: updated.userId,
            );
          } catch (_) {}
          debugPrint('🔄 Access token refreshed cleanly for ${updated.displayRole}.');
          return updated;
        }
        final int? errStatus = res['statusCode'] is int
            ? res['statusCode'] as int
            : int.tryParse((res['statusCode'] ?? '').toString());
        final errCode = (res['code'] ?? '').toString().trim().toUpperCase();
        final errMsg = (res['message'] ?? '').toString().trim();
        final errMsgLower = errMsg.toLowerCase();
        final bool isPermanentRefreshRejection = errStatus == 401 ||
            errStatus == 403 ||
            errCode == 'SESSION_REVOKED' ||
            errCode == 'SESSION_EXPIRED' ||
            errCode == 'REFRESH_TOKEN_REVOKED' ||
            errCode == 'ACCOUNT_DEACTIVATED' ||
            errMsgLower.contains('invalid or expired refresh token') ||
            errMsgLower.contains('refresh token has been revoked');

        if (isPermanentRefreshRejection) {
          // Grace check: another tab may have just rotated the refresh token in encrypted
          // storage milliseconds before this HTTP request reached the server.
          final rechecked = await _readStoredSessionDirect();
          final recheckedRt = (rechecked?.refreshToken ?? '').trim();
          if (rechecked != null &&
              !rechecked.isExpired &&
              recheckedRt.isNotEmpty &&
              recheckedRt != rt) {
            _cachedSession = rechecked;
            _lastRefreshOutcome = AuthRefreshOutcome.succeeded;
            _lastRefreshStatusCode = 200;
            _lastRefreshErrorCode = null;
            _lastRefreshErrorMessage = null;
            ApiService().setAuthToken(rechecked.token);
            return rechecked;
          }

          _lastRefreshOutcome = AuthRefreshOutcome.permanentlyInvalid;
          _lastRefreshStatusCode = errStatus ?? 403;
          _lastRefreshErrorCode = errCode.isNotEmpty ? errCode : 'REFRESH_REJECTED';
          _lastRefreshErrorMessage = errMsg.isNotEmpty
              ? errMsg
              : 'Refresh token is invalid or expired.';
          if (errStatus == 401 &&
              (errCode == 'SESSION_REVOKED' || errCode == 'SESSION_EXPIRED')) {
            if (rechecked == null || recheckedRt == rt || rechecked.token.trim() == session.token.trim()) {
              await clearSession(notifyBackend: false);
            }
            return null;
          }
        } else {
          _lastRefreshOutcome = AuthRefreshOutcome.transientFailure;
          _lastRefreshStatusCode = errStatus;
          _lastRefreshErrorCode = errCode.isNotEmpty ? errCode : null;
          _lastRefreshErrorMessage = errMsg.isNotEmpty
              ? errMsg
              : 'Temporary error refreshing session.';
        }
      } catch (e) {
        _lastRefreshOutcome = AuthRefreshOutcome.transientFailure;
        _lastRefreshStatusCode = null;
        _lastRefreshErrorCode = null;
        _lastRefreshErrorMessage = e.toString();
        debugPrint('⚠️ Access token refresh notice (preserving session): $e');
      }
    } else {
      _lastRefreshOutcome = AuthRefreshOutcome.noRefreshToken;
      _lastRefreshStatusCode = 401;
      _lastRefreshErrorCode = 'REFRESH_TOKEN_MISSING';
      _lastRefreshErrorMessage = 'Refresh token missing.';
    }

    // Also try Supabase session refresh if Supabase holds a live session for the same user
    try {
      final sbClient = SupabaseService.safeClient;
      final sbSession = sbClient?.auth.currentSession;
      if (sbSession != null && sbSession.accessToken.trim().isNotEmpty) {
        final refreshedSb = await sbClient!.auth.refreshSession();
        final freshSbToken = refreshedSb.session?.accessToken.trim() ?? sbSession.accessToken.trim();
        if (freshSbToken.isNotEmpty && freshSbToken != session.token) {
          final updated = session.copyWith(token: freshSbToken);
          _cachedSession = updated;
          _lastRefreshOutcome = AuthRefreshOutcome.succeeded;
          _lastRefreshStatusCode = 200;
          _lastRefreshErrorCode = null;
          _lastRefreshErrorMessage = null;
          ApiService().setAuthToken(freshSbToken);
          try {
            await _secureStorage.write(key: _sessionKey, value: updated.serialize());
            await _secureStorage.write(key: _tokenKey, value: freshSbToken);
            CrossTabSessionSync().publishSessionEvent(
              type: CrossTabSessionEventType.sessionRefreshed,
              userId: updated.userId,
            );
          } catch (_) {}
          return updated;
        }
      }
    } catch (_) {}

    ApiService().setAuthToken(session.token);
    return session;
  }

  /// Ensures persistent session is restored, access token is fresh/set in ApiService,
  /// and role flags are synchronized BEFORE dashboard API calls run.
  Future<UserSession?> ensureAuthenticatedSession({bool forceRefresh = false}) async {
    UserSession? session = _cachedSession;
    session ??= await restoreAppSession();
    if (session == null || session.isExpired) return null;
    if (forceRefresh || session.isAccessTokenExpiringSoon()) {
      session = await refreshAccessTokenIfNeeded(force: forceRefresh) ?? session;
    }
    ApiService().setAuthToken(session.token);
    return session;
  }

  /// Restore user session, bind services, and sync live Supabase records (single-flight safe).
  Future<UserSession?> restoreAppSession() {
    if (_restoreInFlight != null) return _restoreInFlight!;
    final future = _runRestoreAppSession();
    _restoreInFlight = future;
    future.whenComplete(() {
      if (identical(_restoreInFlight, future)) {
        _restoreInFlight = null;
      }
    });
    return future;
  }

  Future<UserSession?> _runRestoreAppSession() async {
    var session = await getSession();
    if (session == null) {
      debugPrint('ℹ️ No active saved session found on app launch.');
      return null;
    }

    debugPrint('⚡ Restoring session for ${session.displayRole} (${session.name ?? session.email ?? session.phone})');
    ApiService().setAuthToken(session.token);

    // Refresh access token proactively if expired/expiring BEFORE issuing any role-gated API calls
    if (session.isAccessTokenExpiringSoon()) {
      session = await refreshAccessTokenIfNeeded(force: true) ?? session;
      ApiService().setAuthToken(session.token);
    }

    // Ensure local storage hydration finishes BEFORE applying authoritative restored session role flags
    // so stale SharedPreferences keys (e.g. sub-admin / clinic session) can never overwrite Admin mode.
    await PatientProblemService().ensureStorageLoaded();

    await AppBadgeService().setActiveUser(
      userId: session.userId,
      role: session.role,
      aliasUserIds: _extractBadgeAliases(session),
    );
    unawaited(FirebaseService.syncFcmTokenAfterLogin(authToken: session.token));

    await bindRealtimeSession(session);

    final normalizedRole = session.role.trim().toLowerCase();

    // 1. Restore Dentist State (never fall back to login phone or synthetic internal email)
    if (normalizedRole.contains('dentist') || normalizedRole.contains('doctor')) {
      final meta = session.metadata;
      final restoredDentistId = (meta['dentistId'] ?? session.userId).toString().trim();
      final restoredUserId = (meta['userId'] ?? session.userId).toString().trim();
      final metaSpec = (meta['specialty'] ?? meta['speciality'] ?? '').toString().trim();
      final effectiveSpec = metaSpec.isNotEmpty ? metaSpec : 'General Medicine';
      final restoredEmail = DoctorModel.sanitizeDisplayEmail(
        meta.containsKey('email') ? meta['email'] : (session.email ?? ''),
      );
      final restoredPersonalPhone = (meta['personalPhone'] ?? meta['personal_phone'] ?? '').toString().trim();
      final restoredPersonalCc = (meta['personalPhoneCountryCode'] ?? meta['personal_phone_country_code'] ?? '+91').toString().trim();
      final restoredClinicPhone = (meta['clinicPhone'] ?? meta['clinic_phone'] ?? '').toString().trim();
      final restoredClinicCc = (meta['clinicPhoneCountryCode'] ?? meta['clinic_phone_country_code'] ?? '+91').toString().trim();
      final restoredClinicFormatted = (meta['clinicPhoneFormatted'] ??
              (restoredClinicPhone.isNotEmpty
                  ? '${restoredClinicCc.isNotEmpty ? restoredClinicCc : '+91'} $restoredClinicPhone'
                  : ''))
          .toString()
          .trim();
      final restoredUseSame = meta['useSameContactNumber'] == true || meta['use_same_contact_number'] == true;
      PatientProblemService().registerDoctor(
        id: restoredDentistId,
        userId: restoredUserId,
        name: (session.name != null && session.name!.trim().isNotEmpty)
            ? session.name!.trim()
            : (restoredEmail.isNotEmpty ? restoredEmail.split('@').first : 'Doctor'),
        email: restoredEmail,
        phone: restoredClinicFormatted,
        personalPhone: restoredPersonalPhone,
        personalPhoneCountryCode: restoredPersonalCc.isNotEmpty ? restoredPersonalCc : '+91',
        clinicPhone: restoredClinicPhone,
        clinicPhoneCountryCode: restoredClinicCc.isNotEmpty ? restoredClinicCc : '+91',
        useSameContactNumber: restoredUseSame,
        canViewPersonalPhone: true,
        licenseNumber: meta['licenseNumber']?.toString() ?? '',
        specialty: effectiveSpec,
        clinicId: (meta['clinicId'] ?? meta['clinic_id'] ?? '').toString(),
        clinicName: meta['clinicName']?.toString() ?? '',
        experienceYears: int.tryParse(meta['experienceYears']?.toString() ?? '5') ?? 5,
        languages: meta['languages'] is List ? List<String>.from(meta['languages']) : ['English'],
        skipApiRegister: true,
      );
    }
    // 1b. Restore Clinic State (always bind Clinic session even if profile fields are incomplete)
    else if (normalizedRole.contains('clinic')) {
      final meta = session.metadata;
      final clinicName = (meta['clinicName'] ?? meta['clinic_name'] ?? session.name ?? '').toString().trim();
      final clinicAddr = (meta['clinicAddress'] ?? meta['clinicLocation'] ?? meta['location'] ?? '').toString().trim();
      final clinicId = (meta['clinicId'] ?? meta['clinic_id'] ?? session.userId).toString().trim();
      final clinicPhone = (meta['clinicPhone'] ?? session.phone ?? '').toString().trim();
      final clinicEmail = (meta['email'] ?? session.email ?? '').toString().trim();
      final List<String> depts = (meta['departments'] is List)
          ? (meta['departments'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
          : const <String>[];
      final List<String> deptIds = (meta['departmentIds'] is List)
          ? (meta['departmentIds'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
          : const <String>[];
      PatientProblemService().setAuthenticatedClinicSession(
        id: clinicId,
        clinicName: clinicName,
        location: clinicAddr,
        phone: clinicPhone.isNotEmpty ? clinicPhone : null,
        email: clinicEmail.isNotEmpty ? clinicEmail : null,
        isFeatured: meta['isFeatured'] == true || meta['is_featured'] == true,
        coverImageUrl: (meta['coverImageUrl'] ?? meta['cover_image_url'] ?? '')?.toString(),
        departments: depts.isNotEmpty ? depts : null,
        departmentIds: deptIds.isNotEmpty ? deptIds : null,
      );
    }
    // 2. Restore Coordinator (Sub-Admin) or Admin State
    else if (normalizedRole.contains('sub-admin') ||
        normalizedRole.contains('subadmin') ||
        normalizedRole.contains('sub_admin') ||
        normalizedRole.contains('coordinator')) {
      final meta = session.metadata;
      List<String> perms = [];
      if (meta['permissions'] is List) {
        perms = List<String>.from((meta['permissions'] as List).map((e) => e.toString()));
      }
      final districts = meta['assignedDistricts'] ?? meta['districts'] ?? meta['districtIds'];
      PatientProblemService().setSubAdminSession(
        id: session.userId,
        name: session.name ?? 'Coordinator',
        email: session.email ?? '',
        phone: session.phone ?? '',
        permissions: perms,
        assignedDistricts: districts is List ? districts : null,
        status: meta['status']?.toString() ?? 'ACTIVE',
      );
    }
    else if (normalizedRole.contains('admin')) {
      PatientProblemService().clearSubAdminSession();
      PatientProblemService().setAdminMode(true);
    }
    // 3. Restore Patient State (explicitly clear stale non-patient role flags so notifications & APIs never resolve as Dentist/Clinic/Admin)
    else if (normalizedRole.contains('patient')) {
      PatientProblemService().setAdminMode(false);
      PatientProblemService().setDentistMode(false);
      PatientProblemService().clearSubAdminSession();
      PatientProblemService().clearDoctorSessionCache();
      PatientProblemService().clearClinicSessionCache();

      final meta = session.metadata;
      Map<String, dynamic> deviceMeta = const {};
      final rawDeviceToken = meta['device_token']?.toString().trim() ?? '';
      if (rawDeviceToken.startsWith('{') && rawDeviceToken.endsWith('}')) {
        try {
          final decoded = jsonDecode(rawDeviceToken);
          if (decoded is Map) {
            deviceMeta = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      }

      Map<String, dynamic> diskProfile = const {};
      try {
        final prefs = await SharedPreferences.getInstance();
        final scopedStr = prefs.getString('dentaguru_patient_profile_${session.userId.trim()}');
        if (scopedStr != null && scopedStr.isNotEmpty) {
          final decoded = jsonDecode(scopedStr);
          if (decoded is Map && decoded['id']?.toString().trim() == session.userId.trim()) {
            diskProfile = Map<String, dynamic>.from(decoded);
          }
        }
      } catch (_) {}

      final rawPhotoCandidate = meta['profilePhoto'] ??
          meta['profileImageUrl'] ??
          meta['profile_image_url'] ??
          meta['photoUrl'] ??
          meta['avatar_url'] ??
          meta['photoBase64'] ??
          meta['biometric_token'] ??
          deviceMeta['profilePhoto'] ??
          deviceMeta['profileImageUrl'] ??
          diskProfile['photoBase64'] ??
          diskProfile['profileImageUrl'];
      final parsedPhoto = PatientProfile.parseProfilePhoto(rawPhotoCandidate);
      final diskUrl = PatientProfile.cleanString(diskProfile['profileImageUrl']);
      final effectivePhotoUrl = parsedPhoto.url ??
          (diskUrl.isNotEmpty ? PatientProfile.parseProfilePhoto(diskUrl).url ?? diskUrl : null);

      final existingCur = PatientProblemService().currentPatient;
      final bool isSamePatient = existingCur.id.trim().isNotEmpty &&
          existingCur.id.trim() == session.userId.trim();

      final activeSession = session;
      String pickRealName() {
        for (final cand in [
          activeSession.name,
          meta['name'],
          meta['fullName'],
          meta['full_name'],
          deviceMeta['name'],
          deviceMeta['fullName'],
          if (isSamePatient) existingCur.name,
          diskProfile['name'],
        ]) {
          final s = PatientProfile.cleanString(cand);
          if (s.isNotEmpty &&
              s.toLowerCase() != 'patient' &&
              !s.toLowerCase().startsWith('user_')) {
            return s;
          }
        }
        return activeSession.name ??
            (activeSession.email?.split('@').first ?? 'Patient');
      }

      final metaLangs = PatientProfile.parseLanguages(
        meta['languages'] ?? deviceMeta['languages'] ?? diskProfile['languages'],
        preferredFallback: meta['preferredLanguage'] ??
            meta['preferred_language'] ??
            deviceMeta['preferredLanguage'] ??
            diskProfile['preferredLanguage'],
      );
      PatientProblemService().updatePatientProfile(
        id: session.userId,
        name: pickRealName(),
        email: session.email ?? PatientProfile.cleanString(diskProfile['email']),
        phone: session.phone ?? PatientProfile.cleanString(diskProfile['phone']),
        age: PatientProfile.cleanString(meta['age'] ?? deviceMeta['age'] ?? diskProfile['age']),
        gender: PatientProfile.cleanString(meta['gender'] ?? deviceMeta['gender'] ?? diskProfile['gender']),
        bloodGroup: PatientProfile.cleanString(meta['bloodGroup'] ?? deviceMeta['bloodGroup'] ?? diskProfile['bloodGroup']),
        emergencyContact: PatientProfile.cleanString(meta['emergencyContact'] ?? deviceMeta['emergencyContact'] ?? diskProfile['emergencyContact'] ?? session.phone),
        address: PatientProfile.cleanString(meta['address'] ?? deviceMeta['address'] ?? diskProfile['address']),
        city: PatientProfile.cleanString(meta['city'] ?? deviceMeta['city'] ?? diskProfile['city']),
        pincode: PatientProfile.cleanString(meta['pincode'] ?? deviceMeta['pincode'] ?? diskProfile['pincode']),
        state: PatientProfile.cleanString(meta['state'] ?? deviceMeta['state'] ?? diskProfile['state']),
        district: PatientProfile.cleanString(meta['district'] ?? deviceMeta['district'] ?? diskProfile['district']),
        districtId: PatientProfile.cleanString(meta['districtId'] ?? meta['district_id'] ?? deviceMeta['districtId'] ?? diskProfile['districtId']),
        languages: metaLangs,
        photoBytes: parsedPhoto.bytes,
        profileImageUrl: effectivePhotoUrl,
        preserveExistingPhoto: isSamePatient,
        syncRemote: false,
      );
      if (metaLangs.isNotEmpty) {
        await PatientLocaleService().restoreLanguageForPatient(
          patientId: session.userId,
          serverPreferredLanguage: (meta['preferredLanguage'] ?? meta['preferred_language'])?.toString(),
          fallbackLanguages: metaLangs,
        );
      }
      final bool restoredCompleted = meta['profileCompleted'] == true;
      final bool restoredExplicitlyIncomplete =
          meta['isNewPatient'] == true ||
              meta['requiresProfileCompletion'] == true ||
              meta['profileCompleted'] == false;
      final PatientRegistrationStatus initialRestoredStatus = restoredCompleted
          ? PatientRegistrationStatus.registered
          : (restoredExplicitlyIncomplete
              ? PatientRegistrationStatus.incomplete
              : PatientProblemService()
                  .evaluateLocalPatientRegistrationStatus(
                    sessionOverride: session,
                  ));
      PatientProblemService().beginPatientRegistrationSession(
        userId: session.canonicalUserId.trim().isNotEmpty
            ? session.canonicalUserId.trim()
            : session.userId.trim(),
        initialStatus: initialRestoredStatus,
      );
      unawaited(PatientProblemService().syncCurrentPatientProfileFromApi());
    }

    // Immediately fetch notifications scoped to the restored session BEFORE slower background syncs complete
    try {
      final restoredNotifRole = normalizedRole.contains('patient')
          ? 'Patient'
          : (normalizedRole.contains('dentist') || normalizedRole.contains('doctor')
              ? 'Dentist'
              : (normalizedRole.contains('clinic') ? 'Clinic' : 'Admin'));
      unawaited(
        PatientProblemService().syncNotificationsFromApi(
          role: restoredNotifRole,
          userId: session.userId,
        ),
      );
    } catch (e) {
      debugPrint('⚠️ Immediate notification sync notice during session restore: $e');
    }

    // Always trigger background sync from Supabase DB AFTER auth token & role flags are fully restored
    try {
      PatientProblemService().syncAllDataFromApi(forceRefresh: true);
    } catch (e) {
      debugPrint('⚠️ Background data sync error during session restore: $e');
    }

    return session;
  }

  /// Update the current session metadata when user modifies their profile
  Future<void> updateSessionUser({
    String? name,
    String? phone,
    String? email,
    Map<String, dynamic>? additionalMetadata,
  }) async {
    final current = await getSession();
    if (current == null) return;

    final updatedMetadata = Map<String, dynamic>.from(current.metadata);
    if (additionalMetadata != null) {
      updatedMetadata.addAll(additionalMetadata);
    }

    final updated = current.copyWith(
      name: name ?? current.name,
      phone: phone ?? current.phone,
      email: email ?? current.email,
      metadata: updatedMetadata,
    );

    _cachedSession = updated;

    try {
      await _secureStorage.write(key: _sessionKey, value: updated.serialize());
      debugPrint('🔄 Updated persistent session details for ${updated.name ?? updated.email}');
    } catch (e) {
      debugPrint('⚠️ Error updating secure session: $e');
    }
  }

  /// Explicitly clear session on user logout.
  /// Revokes ONLY the current device session on the backend (preserving all other logged-in devices)
  /// and uses `SignOutScope.local` on Supabase Auth so other devices stay signed in.
  Future<void> clearSession({bool notifyBackend = true}) async {
    final previousSession = _cachedSession;
    if (notifyBackend && previousSession != null && previousSession.token.trim().isNotEmpty) {
      try {
        final fcmToken = await FirebaseService.getCachedOrCurrentFcmToken();
        await ApiService().logoutCurrentDevice(
          sessionId: previousSession.sessionId,
          fcmToken: fcmToken,
        );
      } catch (_) {}
    }

    unawaited(AppBadgeService().clearBadge(clearActiveUser: true));
    unawaited(FirebaseService.cancelAllLocalNotifications());

    _cachedSession = null;
    try {
      await _secureStorage.delete(key: _sessionKey);
      await _secureStorage.delete(key: _tokenKey);
      await _secureStorage.delete(key: _refreshTokenKey);
      await _secureStorage.delete(key: _roleKey);
      await _secureStorage.delete(key: _userIdKey);
      CrossTabSessionSync().publishSessionEvent(
        type: CrossTabSessionEventType.sessionCleared,
        userId: previousSession?.userId ?? '',
      );
    } catch (e) {
      debugPrint('⚠️ Error deleting secure storage session keys: $e');
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      const staticKeysToScrub = <String>[
        'dentaguru_sub_admin_session',
        'dentaguru_last_active_role',
        'dentaguru_last_active_email',
        'dentaguru_last_active_phone',
        'dentaguru_medical_records',
        'dentaguru_all_patients',
        'dentaguru_requests',
        'dentaguru_dentist_assigned_requests',
        'dentaguru_app_notifications',
        'dentaguru_clinic_session',
        'dentaguru_patient_profile',
        'dentaguru_current_doctor',
      ];
      for (final key in staticKeysToScrub) {
        await prefs.remove(key);
      }
      // Also scrub per-user cached profile keys to prevent cross-account PII leakage on shared devices
      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith('dentaguru_patient_profile_') ||
            key.startsWith('dentaguru_current_doctor_')) {
          await prefs.remove(key);
        }
      }
    } catch (_) {}

    ApiService().clearAuthToken();
    try {
      SupabaseService().clearRealtimeAuth();
    } catch (_) {}
    try {
      await PatientProblemService().clearAllAccountCaches();
    } catch (_) {}
    try {
      await AppBadgeService().clearBadge(clearActiveUser: true);
    } catch (_) {}
    try {
      PatientLocaleService().resetInMemoryOnLogout();
    } catch (_) {}

    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}

    debugPrint('🚪 Current device session wiped clean. App returned to unauthenticated state.');
  }

  /// Extracts secondary entity IDs (`dentistId`, `doctorId`, `clinicId`, `userId`)
  /// belonging to the authenticated session so `AppBadgeService` recognizes both
  /// `users.id` and entity-scoped IDs without allowing cross-account bleed.
  List<String> _extractBadgeAliases(UserSession session) {
    final aliases = <String>{};
    final meta = session.metadata;
    for (final key in const [
      'dentistId',
      'dentist_id',
      'doctorId',
      'doctor_id',
      'clinicId',
      'clinic_id',
      'userId',
      'user_id',
    ]) {
      final raw = (meta[key] ?? '').toString().trim();
      if (raw.isNotEmpty && raw != session.userId.trim()) {
        aliases.add(raw);
      }
    }
    return aliases.toList();
  }
}
