import 'dart:async';
import 'package:flutter/foundation.dart';
import 'cross_tab_session_sync_stub.dart'
    if (dart.library.js_interop) 'cross_tab_session_sync_web.dart';

/// Non-sensitive cross-tab lifecycle signal types.
/// NEVER includes JWTs, refresh tokens, or secrets — sibling tabs reload
/// credentials exclusively from AES-GCM encrypted `FlutterSecureStorage`.
enum CrossTabSessionEventType {
  sessionSaved,
  sessionRefreshed,
  sessionCleared,
}

class CrossTabSessionEvent {
  final CrossTabSessionEventType type;
  final String userId;
  final String senderId;
  final int epochMs;

  const CrossTabSessionEvent({
    required this.type,
    required this.userId,
    required this.senderId,
    required this.epochMs,
  });
}

abstract class CrossTabLockBackend {
  String get tabId;
  Stream<CrossTabSessionEvent> get onExternalSessionEvent;

  Future<T> runWithRefreshLock<T>(Future<T> Function() action);

  void publishSessionEvent({
    required CrossTabSessionEventType type,
    required String userId,
  });

  void dispose() {}
}

/// Platform-aware cross-tab coordinator for browser sessions.
/// - On Web: coordinates via `navigator.locks` (with `localStorage` mutex fallback),
///   `BroadcastChannel`, and `window` `storage` events without storing or
///   transmitting any secrets in plain storage or channel messages.
/// - On Mobile/Desktop native: no-op pass-through leaving mobile auth untouched.
class CrossTabSessionSync {
  static final CrossTabSessionSync _instance = CrossTabSessionSync._internal();
  factory CrossTabSessionSync() => _instance;
  CrossTabSessionSync._internal() : _backend = createPlatformCrossTabBackend();

  CrossTabLockBackend _backend;
  CrossTabLockBackend? _defaultBackend;
  final StreamController<CrossTabSessionEvent> _eventRelay =
      StreamController<CrossTabSessionEvent>.broadcast();
  StreamSubscription<CrossTabSessionEvent>? _backendSub;
  bool _needsStorageReload = false;

  String get tabId => _backend.tabId;

  bool get needsStorageReload => _needsStorageReload;

  void markNeedsStorageReload() {
    _needsStorageReload = true;
  }

  bool consumeNeedsStorageReload() {
    final val = _needsStorageReload;
    _needsStorageReload = false;
    return val;
  }

  Stream<CrossTabSessionEvent> get onExternalSessionEvent {
    _ensureBackendSubscribed();
    return _eventRelay.stream;
  }

  void _ensureBackendSubscribed() {
    if (_backendSub != null) return;
    _backendSub = _backend.onExternalSessionEvent.listen((event) {
      if (event.senderId == _backend.tabId) return;
      _needsStorageReload = true;
      if (!_eventRelay.isClosed) {
        _eventRelay.add(event);
      }
    });
  }

  /// Acquires an exclusive cross-tab refresh lock before calling `/auth/refresh`.
  Future<T> runWithRefreshLock<T>(Future<T> Function() action) {
    _ensureBackendSubscribed();
    return _backend.runWithRefreshLock(action);
  }

  /// Broadcasts a non-sensitive session change notification to sibling tabs.
  void publishSessionEvent({
    required CrossTabSessionEventType type,
    required String userId,
  }) {
    _ensureBackendSubscribed();
    _needsStorageReload = false;
    _backend.publishSessionEvent(type: type, userId: userId);
  }

  @visibleForTesting
  void setBackendForTest(CrossTabLockBackend? backend) {
    _defaultBackend ??= _backend;
    _backendSub?.cancel();
    _backendSub = null;
    if (backend == null) {
      _backend = _defaultBackend!;
    } else {
      _backend = backend;
    }
    _needsStorageReload = false;
    _ensureBackendSubscribed();
  }

  @visibleForTesting
  void resetForTest() {
    _needsStorageReload = false;
    setBackendForTest(null);
  }
}
