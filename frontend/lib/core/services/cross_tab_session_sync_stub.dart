import 'dart:async';
import 'dart:math';
import 'cross_tab_session_sync.dart';

CrossTabLockBackend createPlatformCrossTabBackend() =>
    _StubCrossTabLockBackend();

class _StubCrossTabLockBackend implements CrossTabLockBackend {
  _StubCrossTabLockBackend() {
    final rng = Random();
    _tabId = 'native_${rng.nextInt(1 << 30).toRadixString(16)}';
  }

  late final String _tabId;

  @override
  String get tabId => _tabId;

  @override
  Stream<CrossTabSessionEvent> get onExternalSessionEvent =>
      const Stream<CrossTabSessionEvent>.empty();

  @override
  Future<T> runWithRefreshLock<T>(Future<T> Function() action) => action();

  @override
  void publishSessionEvent({
    required CrossTabSessionEventType type,
    required String userId,
  }) {
    // No-op on native mobile/desktop platforms.
  }

  @override
  void dispose() {}
}
