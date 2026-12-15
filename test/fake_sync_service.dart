import 'dart:async';

import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_service.dart';

/// A sync that only remembers what it was told to do.
class FakeSyncService implements SyncService {
  final _states = StreamController<SyncState>.broadcast(sync: true);
  final List<String> calls = [];

  /// What the next starts do. Works when empty.
  final List<SyncPhase> failures = [];

  @override
  bool isRunning = false;

  @override
  SyncState state = SyncState.idle;

  @override
  Stream<SyncState> get states => _states.stream;

  void _publish(SyncPhase phase) =>
      _states.add(state = SyncState(phase: phase));

  @override
  Future<void> start() async {
    calls.add('start');
    final failure = failures.isEmpty ? null : failures.removeAt(0);
    isRunning = failure != SyncPhase.error;
    _publish(failure ?? SyncPhase.searching);
    if (failure == SyncPhase.error) throw StateError('port in use');
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    isRunning = false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
