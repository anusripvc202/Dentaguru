import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../core/models/user_session.dart';
import '../../core/services/api_service.dart';
import '../../core/services/cross_tab_session_sync.dart';
import '../../core/services/session_service.dart';
import 'admin_web_metrics_service.dart';
import 'admin_web_router.dart';

/// GS HEALTH — Dedicated Admin Web Session & Token Recovery Guard
///
/// Strictly isolated to the Admin Web Portal (`lib/features/admin_web/`).
/// Never imported by `lib/main.dart` or any mobile screen.
///
/// Responsibilities:
/// 1. Ensures `ApiService` holds the current authenticated Admin/Sub-Admin JWT
///    before protected Admin Web API calls execute.
/// 2. Detects `401` and token-expiry/invalid-signature `403` responses without
///    confusing legitimate RBAC permission denials (e.g. "Main Admin access required").
/// 3. Automatically attempts a single-flight token refresh via `SessionService`
///    (`/auth/refresh`) and retries the failed request once with the new JWT.
/// 4. When refresh fails or no valid session can be restored, clears ONLY the
///    local Admin Web session cleanly and emits [sessionExpiredNotice] so
///    `AdminWebShellScreen` redirects immediately to `/login?expired=1`.
class AdminWebSessionGuard {
  static final AdminWebSessionGuard _instance =
      AdminWebSessionGuard._internal();
  factory AdminWebSessionGuard() => _instance;
  AdminWebSessionGuard._internal();

  /// Emits a non-null message whenever the Admin Web session cannot be
  /// refreshed and requires fresh Mobile OTP sign-in.
  final ValueNotifier<String?> sessionExpiredNotice =
      ValueNotifier<String?>(null);

  Future<void>? _expiryInFlight;

  @visibleForTesting
  void resetForTest() {
    _expiryInFlight = null;
    sessionExpiredNotice.value = null;
  }

  /// Clears any pending expired-session banner (called after fresh Admin OTP login).
  void acknowledgeSessionExpired() {
    sessionExpiredNotice.value = null;
  }

  /// Synchronizes `ApiService` immediately after successful Admin Web OTP login.
  void onFreshAdminLogin({required String token}) {
    final clean = token.trim();
    if (clean.isNotEmpty) {
      ApiService().setAuthToken(clean);
    }
    _expiryInFlight = null;
    sessionExpiredNotice.value = null;
  }

  /// Returns true ONLY when an API response indicates an invalid, missing,
  /// expired, or revoked JWT — never for legitimate RBAC role/permission 403s.
  static bool isTokenAuthFailure(Map<String, dynamic> res) {
    if (res['success'] == true) return false;

    final int? statusCode = res['statusCode'] is int
        ? res['statusCode'] as int
        : int.tryParse((res['statusCode'] ?? res['status'] ?? '').toString());
    final String code = (res['code'] ?? '').toString().trim().toUpperCase();
    final String msg = (res['message'] ?? '').toString().trim().toLowerCase();

    const tokenErrorCodes = {
      'SESSION_REVOKED',
      'SESSION_EXPIRED',
      'TOKEN_EXPIRED',
      'INVALID_TOKEN',
      'UNAUTHORIZED',
    };
    if (tokenErrorCodes.contains(code)) return true;

    if (statusCode == 401) return true;

    final bool looksLikeTokenFailure =
        msg.contains('invalid or expired token') ||
            msg.contains('invalid or expired refresh token') ||
            msg.contains('token expired') ||
            msg.contains('jwt expired') ||
            msg.contains('invalid signature') ||
            msg.contains('invalid token') ||
            msg.contains('authorization header missing') ||
            msg.contains('session expired') ||
            msg.contains('session revoked') ||
            msg.contains('authentication required') ||
            msg.contains('not authenticated');

    if (statusCode == 403 && looksLikeTokenFailure) return true;
    if (statusCode == null && looksLikeTokenFailure) return true;

    return false;
  }

  /// Called during `adminWebRouter` bootstrap / browser refresh.
  /// Restores and proactively refreshes expiring access tokens.
  /// Returns `null` (and clears dead local credentials) if the token is already
  /// expired and cannot be refreshed so the router redirects to `/login?expired=1`.
  Future<UserSession?> ensureFreshSessionOnBootstrap(
      UserSession? session) async {
    SessionService().ensureCrossTabSyncInitialized();
    var activeSession = session;
    if (CrossTabSessionSync().needsStorageReload) {
      activeSession = await SessionService().reloadSessionFromStorage();
    }
    if (activeSession == null) return null;
    if (activeSession.isExpired || activeSession.token.trim().isEmpty) {
      await SessionService().clearSession(notifyBackend: false);
      return null;
    }
    if (!isAuthorizedAdminWebRole(activeSession.role)) {
      await SessionService().clearSession(notifyBackend: false);
      return null;
    }

    ApiService().setAuthToken(activeSession.token);

    if (activeSession.isAccessTokenExpiringSoon(minRemaining: const Duration(minutes: 5))) {
      final previousToken = activeSession.token.trim();
      final refreshed =
          await SessionService().refreshAccessTokenIfNeeded(force: true);
      final outcome = SessionService().lastRefreshOutcome;

      if (refreshed == null ||
          refreshed.token.trim().isEmpty ||
          outcome == AuthRefreshOutcome.permanentlyInvalid ||
          outcome == AuthRefreshOutcome.noSession) {
        await SessionService().clearSession(notifyBackend: false);
        return null;
      }

      // On transient network/server errors while access token is still valid, preserve the session.
      final strictlyExpired =
          refreshed.isAccessTokenExpiringSoon(minRemaining: Duration.zero);
      if (strictlyExpired &&
          outcome != AuthRefreshOutcome.succeeded &&
          refreshed.token.trim() == previousToken) {
        await SessionService().clearSession(notifyBackend: false);
        return null;
      }

      ApiService().setAuthToken(refreshed.token);
      return refreshed;
    }

    return activeSession;
  }

  /// Proactively refreshes the Admin Web session on tab focus / app resume / timer,
  /// reloading encrypted storage first so sibling-tab rotations are adopted immediately.
  Future<UserSession?> handleResumeRefresh() async {
    SessionService().ensureCrossTabSyncInitialized();
    final bool hadCachedSession = SessionService().currentSession != null;
    final session = await SessionService().reloadSessionFromStorage();
    if (session == null) {
      if (hadCachedSession) {
        await expireSessionAndNotify(
          message:
              'Your administrator session was signed out in another tab or has expired. Please sign in again with your registered mobile number and OTP.',
        );
      }
      return null;
    }
    if (session.token.trim().isEmpty ||
        !isAuthorizedAdminWebRole(session.role)) {
      return null;
    }
    if (session.isAccessTokenExpiringSoon(minRemaining: const Duration(minutes: 5))) {
      final refreshed =
          await SessionService().refreshAccessTokenIfNeeded(force: true);
      final outcome = SessionService().lastRefreshOutcome;
      if (outcome == AuthRefreshOutcome.permanentlyInvalid ||
          outcome == AuthRefreshOutcome.noSession) {
        await expireSessionAndNotify(
          message:
              'Your administrator session has expired or is no longer valid. Please sign in again with your registered mobile number and OTP.',
        );
        return null;
      }
      if (refreshed != null && refreshed.token.trim().isNotEmpty) {
        ApiService().setAuthToken(refreshed.token);
        return refreshed;
      }
    }
    ApiService().setAuthToken(session.token);
    return session;
  }

  /// Executes a protected Admin Web API call with:
  /// 1. Pre-flight session & Authorization token hydration.
  /// 2. Concurrency-safe token comparison using the exact token sent on attempt 1.
  /// 3. Automatic single-flight token refresh + single retry on `401`/`403` token failure.
  /// 4. Preserves valid sessions on transient refresh network/5xx glitches; clears &
  ///    redirects to `/login?expired=1` only when the session is permanently invalid/expired.
  Future<Map<String, dynamic>> executeAuthenticatedCall(
    Future<Map<String, dynamic>> Function() request, {
    bool requireHydratedSession = true,
  }) async {
    SessionService().ensureCrossTabSyncInitialized();
    if (requireHydratedSession) {
      UserSession? session = SessionService().currentSession;
      final bool hasInMemoryToken =
          (ApiService().currentToken ?? '').trim().isNotEmpty;
      if (CrossTabSessionSync().needsStorageReload ||
          (session == null && !hasInMemoryToken)) {
        session = await SessionService().reloadSessionFromStorage();
      }
      if (session != null && session.token.trim().isNotEmpty) {
        if (session.isAccessTokenExpiringSoon(minRemaining: const Duration(minutes: 5))) {
          final refreshed =
              await SessionService().refreshAccessTokenIfNeeded(force: true);
          if (refreshed != null && refreshed.token.trim().isNotEmpty) {
            ApiService().setAuthToken(refreshed.token);
          } else {
            ApiService().setAuthToken(session.token);
          }
        } else {
          ApiService().setAuthToken(session.token);
        }
      }
    }

    // Capture the exact Bearer token used for attempt 1 BEFORE invoking request()
    // so overlapping requests and sibling tabs can detect when another caller rotated it.
    final String sentToken =
        (ApiService().currentToken ?? SessionService().currentSession?.token ?? '')
            .trim();

    final firstRes = await request();
    if (firstRes['success'] == true || !isTokenAuthFailure(firstRes)) {
      return firstRes;
    }

    // If a sibling concurrent request or another browser tab already rotated
    // encrypted storage while firstRes was in flight, adopt that newer token
    // immediately instead of calling /auth/refresh with an older refresh token.
    final String inMemoryToken =
        (SessionService().currentSession?.token ?? ApiService().currentToken ?? '')
            .trim();
    if (sentToken.isNotEmpty &&
        inMemoryToken.isNotEmpty &&
        inMemoryToken != sentToken) {
      ApiService().setAuthToken(inMemoryToken);
      final siblingRetryRes = await request();
      if (siblingRetryRes['success'] == true || !isTokenAuthFailure(siblingRetryRes)) {
        return siblingRetryRes;
      }
    }

    final bool canReloadFromStorage = kIsWeb ||
        SessionService().currentSession != null ||
        CrossTabSessionSync().needsStorageReload;
    if (canReloadFromStorage) {
      final reloadedAfterFailure = await SessionService().reloadSessionFromStorage();
      final String reloadedToken = (reloadedAfterFailure?.token ?? '').trim();
      if (sentToken.isNotEmpty &&
          reloadedToken.isNotEmpty &&
          reloadedToken != sentToken &&
          reloadedToken != inMemoryToken) {
        ApiService().setAuthToken(reloadedToken);
        final crossTabRetryRes = await request();
        if (crossTabRetryRes['success'] == true || !isTokenAuthFailure(crossTabRetryRes)) {
          return crossTabRetryRes;
        }
      }
    }

    // Otherwise execute a single-flight refresh via /auth/refresh
    final String tokenBeforeRefresh =
        (SessionService().currentSession?.token ?? ApiService().currentToken ?? sentToken)
            .trim();
    final refreshed =
        await SessionService().refreshAccessTokenIfNeeded(force: true);
    final outcome = SessionService().lastRefreshOutcome;

    final bool refreshSucceeded = refreshed != null &&
        refreshed.token.trim().isNotEmpty &&
        (outcome == AuthRefreshOutcome.succeeded ||
            refreshed.token.trim() != tokenBeforeRefresh);

    if (refreshSucceeded) {
      ApiService().setAuthToken(refreshed.token);
      final retryRes = await request();
      if (retryRes['success'] == true || !isTokenAuthFailure(retryRes)) {
        return retryRes;
      }
      await expireSessionAndNotify(
        message:
            'Your administrator session has expired. Please sign in again with your registered mobile number and OTP.',
      );
      return retryRes;
    }

    // Transient network / 5xx error during refresh: do NOT force-logout an active Admin.
    if (outcome == AuthRefreshOutcome.transientFailure &&
        SessionService().currentSession != null) {
      return {
        ...firstRes,
        'success': false,
        'transientRefreshError': true,
        'sessionExpired': false,
        'message':
            'Temporary connection issue while refreshing your administrator session. Please retry.',
      };
    }

    // Permanent refresh rejection or unrecoverable dead session -> fail closed & redirect
    await expireSessionAndNotify(
      message:
          'Your administrator session has expired or is no longer valid. Please sign in again with your registered mobile number and OTP.',
    );
    return {
      ...firstRes,
      'success': false,
      'sessionExpired': true,
      'message':
          'Your administrator session has expired. Redirecting to Admin OTP sign-in...',
    };
  }

  /// Single-flight clean web logout + notification so `AdminWebShellScreen`
  /// redirects cleanly to `/login?expired=1`.
  Future<void> expireSessionAndNotify({String? message}) {
    if (_expiryInFlight != null) return _expiryInFlight!;
    final resolvedMsg = (message != null && message.trim().isNotEmpty)
        ? message.trim()
        : 'Your administrator session has expired. Please sign in again with your registered mobile number and OTP.';
    final future = () async {
      ApiService().clearAuthToken();
      AdminWebMetricsService().reset(notify: false);
      try {
        await SessionService()
            .clearSession(notifyBackend: false)
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
      sessionExpiredNotice.value = resolvedMsg;
    }();
    _expiryInFlight = future;
    future.whenComplete(() {
      if (identical(_expiryInFlight, future)) {
        _expiryInFlight = null;
      }
    });
    return future;
  }
}
