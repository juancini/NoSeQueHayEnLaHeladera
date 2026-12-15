import 'dart:async';

import 'package:flutter/widgets.dart';

import 'sync_service.dart';

/// Keeps sync running while the app is open and there is a household.
///
/// When it can't start, or this phone can't be found by the others, it tries
/// again with increasing waits, and right away when the app comes back.
class AutoSync with WidgetsBindingObserver {
  AutoSync(this._service) {
    WidgetsBinding.instance.addObserver(this);
    _states = _service.states.listen(_onState);
  }

  static const _firstRetry = Duration(seconds: 5);
  static const _longestRetry = Duration(minutes: 1);

  final SyncService _service;
  late final StreamSubscription<SyncState> _states;

  String? _householdId;
  Timer? _retry;
  Duration _nextRetry = _firstRetry;
  bool _inForeground = true;
  bool _disposed = false;

  /// Starting and stopping never overlap.
  Future<void> _operation = Future.value();

  /// Call it when the household is known and whenever it changes.
  Future<void> setHousehold(String? householdId) {
    if (householdId == _householdId) return _operation;
    _householdId = householdId;
    _cancelRetry();
    return _run(householdId == null ? _service.stop : _service.start);
  }

  /// Starts now instead of waiting for the next try.
  Future<void> retry() {
    _cancelRetry();
    return _householdId == null ? _operation : _run(_service.start);
  }

  Future<void> _run(Future<void> Function() action) =>
      _operation = _operation.then((_) async {
        if (_disposed) return;
        try {
          await action();
        } catch (_) {
          // The service already published what happened.
        }
      });

  void _onState(SyncState state) {
    switch (state.phase) {
      case SyncPhase.synced:
        _nextRetry = _firstRetry;
      case SyncPhase.discoveryUnavailable:
        _scheduleRetry();
      case SyncPhase.error when !_service.isRunning:
        _scheduleRetry();
      default:
        break;
    }
  }

  void _scheduleRetry() {
    if (_disposed ||
        !_inForeground ||
        _householdId == null ||
        (_retry?.isActive ?? false)) {
      return;
    }
    _retry = Timer(_nextRetry, () => unawaited(_run(_service.start)));
    final doubled = _nextRetry * 2;
    _nextRetry = doubled > _longestRetry ? _longestRetry : doubled;
  }

  void _cancelRetry() {
    _retry?.cancel();
    _nextRetry = _firstRetry;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _inForeground = false;
      _cancelRetry();
    } else if (state == AppLifecycleState.resumed) {
      _inForeground = true;
      // While it runs, the service takes care of itself.
      if (!_service.isRunning) unawaited(retry());
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _retry?.cancel();
    await _states.cancel();
  }
}
