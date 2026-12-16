import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';
import 'cross_tab_session_sync.dart';

CrossTabLockBackend createPlatformCrossTabBackend() =>
    _WebCrossTabLockBackend();

class _WebCrossTabLockBackend implements CrossTabLockBackend {
  static const String _lockName = 'gs_health_admin_web_refresh_lock';
  static const String _channelName = 'gs_health_admin_web_session';
  static const String _signalStorageKey = 'gs_health_admin_web_session_signal';
  static const String _mutexStorageKey = 'gs_health_admin_web_refresh_mutex';
  static const String _secureSessionKeySuffix = 'dentaguru_secure_auth_session';
  static const int _mutexLeaseMs = 10000;

  late final String _tabId;
  final StreamController<CrossTabSessionEvent> _controller =
      StreamController<CrossTabSessionEvent>.broadcast();
  JSObject? _channel;
  JSFunction? _channelMessageHandler;
  JSFunction? _storageEventHandler;
  int _lastDispatchedEpoch = 0;

  _WebCrossTabLockBackend() {
    final rng = Random.secure();
    final bytes = List<int>.generate(8, (_) => rng.nextInt(256));
    _tabId =
        'tab_${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
    _initListeners();
  }

  @override
  String get tabId => _tabId;

  @override
  Stream<CrossTabSessionEvent> get onExternalSessionEvent => _controller.stream;

  void _initListeners() {
    try {
      final bcCtor = globalContext['BroadcastChannel'];
      if (bcCtor != null && bcCtor.typeofEquals('function')) {
        final channel = (bcCtor as JSFunction)
            .callAsConstructor<JSObject>(_channelName.toJS);
        _channel = channel;
        _channelMessageHandler = ((JSObject event) {
          _handleSignalPayload(event['data']?.dartify()?.toString());
        }).toJS;
        channel.setProperty('onmessage'.toJS, _channelMessageHandler);
      }
    } catch (_) {
      // BroadcastChannel unavailable; window storage event still works.
    }

    try {
      _storageEventHandler = ((JSObject event) {
        final key = event['key']?.dartify()?.toString() ?? '';
        final newValue = event['newValue']?.dartify()?.toString();
        if (key == _signalStorageKey) {
          _handleSignalPayload(newValue);
        } else if (key.endsWith(_secureSessionKeySuffix)) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if ((nowMs - _lastDispatchedEpoch).abs() < 40) return;
          _lastDispatchedEpoch = nowMs;
          _emitEvent(
            CrossTabSessionEvent(
              type: (newValue == null || newValue.trim().isEmpty)
                  ? CrossTabSessionEventType.sessionCleared
                  : CrossTabSessionEventType.sessionRefreshed,
              userId: '',
              senderId: 'external_storage',
              epochMs: nowMs,
            ),
          );
        }
      }).toJS;
      globalContext.callMethod(
        'addEventListener'.toJS,
        'storage'.toJS,
        _storageEventHandler,
      );
    } catch (_) {
      // Restricted browser storage context; graceful no-op.
    }
  }

  void _handleSignalPayload(String? raw) {
    if (raw == null || raw.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final senderId = (decoded['senderId'] ?? '').toString().trim();
      if (senderId.isEmpty || senderId == _tabId) return;

      final typeName = (decoded['type'] ?? '').toString().trim();
      CrossTabSessionEventType? type;
      for (final candidate in CrossTabSessionEventType.values) {
        if (candidate.name == typeName) {
          type = candidate;
          break;
        }
      }
      if (type == null) return;

      final epochMs = decoded['epochMs'] is int
          ? decoded['epochMs'] as int
          : int.tryParse((decoded['epochMs'] ?? '').toString()) ??
              DateTime.now().millisecondsSinceEpoch;

      _lastDispatchedEpoch = epochMs;
      _emitEvent(
        CrossTabSessionEvent(
          type: type,
          userId: (decoded['userId'] ?? '').toString().trim(),
          senderId: senderId,
          epochMs: epochMs,
        ),
      );
    } catch (_) {}
  }

  void _emitEvent(CrossTabSessionEvent event) {
    if (!_controller.isClosed) {
      _controller.add(event);
    }
  }

  @override
  Future<T> runWithRefreshLock<T>(Future<T> Function() action) async {
    try {
      final navAny = globalContext['navigator'];
      if (navAny != null && navAny.typeofEquals('object')) {
        final nav = navAny as JSObject;
        final locksAny = nav['locks'];
        if (locksAny != null && locksAny.typeofEquals('object')) {
          final locks = locksAny as JSObject;
          T? result;
          Object? capturedError;
          StackTrace? capturedStack;

          final jsCallback = ((JSAny? _) {
            final future = () async {
              try {
                result = await action();
              } catch (e, st) {
                capturedError = e;
                capturedStack = st;
              }
            }();
            return future.toJS;
          }).toJS;

          final lockPromise = locks.callMethod<JSPromise<JSAny?>>(
            'request'.toJS,
            _lockName.toJS,
            jsCallback,
          );
          await lockPromise.toDart;
          if (capturedError != null) {
            Error.throwWithStackTrace(
              capturedError!,
              capturedStack ?? StackTrace.current,
            );
          }
          return result as T;
        }
      }
    } catch (_) {
      // Fallback to localStorage mutex below if Web Locks API throws/unavailable
    }

    return _runWithLocalStorageMutex(action);
  }

  Future<T> _runWithLocalStorageMutex<T>(Future<T> Function() action) async {
    final storageAny = globalContext['localStorage'];
    if (storageAny == null || !storageAny.typeofEquals('object')) {
      return action();
    }
    final storage = storageAny as JSObject;
    bool acquired = false;
    final rng = Random();

    for (int attempt = 0; attempt < 80; attempt++) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      try {
        final existingRaw =
            storage.callMethod<JSString?>('getItem'.toJS, _mutexStorageKey.toJS)?.toDart;
        bool canClaim = existingRaw == null || existingRaw.trim().isEmpty;
        if (!canClaim) {
          try {
            final parsed = jsonDecode(existingRaw);
            if (parsed is Map) {
              final exp = parsed['expiresAt'] is int
                  ? parsed['expiresAt'] as int
                  : int.tryParse((parsed['expiresAt'] ?? '').toString()) ?? 0;
              final owner = (parsed['owner'] ?? '').toString();
              if (exp < nowMs || owner == _tabId) {
                canClaim = true;
              }
            } else {
              canClaim = true;
            }
          } catch (_) {
            canClaim = true;
          }
        }

        if (canClaim) {
          final claimPayload = jsonEncode({
            'owner': _tabId,
            'expiresAt': nowMs + _mutexLeaseMs,
          });
          storage.callMethod(
            'setItem'.toJS,
            _mutexStorageKey.toJS,
            claimPayload.toJS,
          );
          await Future<void>.delayed(const Duration(milliseconds: 12));
          final verifyRaw =
              storage.callMethod<JSString?>('getItem'.toJS, _mutexStorageKey.toJS)?.toDart;
          if (verifyRaw != null) {
            final verifyParsed = jsonDecode(verifyRaw);
            if (verifyParsed is Map && verifyParsed['owner'] == _tabId) {
              acquired = true;
              break;
            }
          }
        }
      } catch (_) {
        break;
      }

      await Future<void>.delayed(
        Duration(milliseconds: 50 + rng.nextInt(50)),
      );
    }

    try {
      return await action();
    } finally {
      if (acquired) {
        try {
          final currentRaw =
              storage.callMethod<JSString?>('getItem'.toJS, _mutexStorageKey.toJS)?.toDart;
          if (currentRaw != null) {
            final parsed = jsonDecode(currentRaw);
            if (parsed is Map && parsed['owner'] == _tabId) {
              storage.callMethod('removeItem'.toJS, _mutexStorageKey.toJS);
            }
          }
        } catch (_) {}
      }
    }
  }

  @override
  void publishSessionEvent({
    required CrossTabSessionEventType type,
    required String userId,
  }) {
    // Non-sensitive signal metadata ONLY — never includes tokens or secrets.
    final payload = jsonEncode({
      'type': type.name,
      'userId': userId.trim(),
      'senderId': _tabId,
      'epochMs': DateTime.now().millisecondsSinceEpoch,
    });

    try {
      _channel?.callMethod('postMessage'.toJS, payload.toJS);
    } catch (_) {}

    try {
      final storageAny = globalContext['localStorage'];
      if (storageAny != null && storageAny.typeofEquals('object')) {
        (storageAny as JSObject).callMethod(
          'setItem'.toJS,
          _signalStorageKey.toJS,
          payload.toJS,
        );
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    try {
      if (_storageEventHandler != null) {
        globalContext.callMethod(
          'removeEventListener'.toJS,
          'storage'.toJS,
          _storageEventHandler,
        );
      }
    } catch (_) {}
    try {
      _channel?.callMethod('close'.toJS);
    } catch (_) {}
    _controller.close();
  }
}
