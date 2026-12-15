import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/auto_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_service.dart';

class _SyncService implements SyncService {
  final _states = StreamController<SyncState>.broadcast(sync: true);
  final List<String> calls = [];

  /// What the next starts do. Works when empty.
  final List<SyncPhase> failures = [];

  @override
  bool isRunning = false;

  @override
  Stream<SyncState> get states => _states.stream;

  @override
  Future<void> start() async {
    calls.add('start');
    final failure = failures.isEmpty ? null : failures.removeAt(0);
    isRunning = failure != SyncPhase.error;
    _states.add(SyncState(phase: failure ?? SyncPhase.searching));
    if (failure == SyncPhase.error) throw StateError('port in use');
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    isRunning = false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

void main() {
  late _SyncService service;
  late AutoSync autoSync;

  Future<void> open(WidgetTester tester) async {
    service = _SyncService();
    autoSync = AutoSync(service);
    addTearDown(autoSync.dispose);
  }

  /// The phone goes through every state in between.
  void setForeground(WidgetTester tester, {required bool foreground}) {
    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    final states = foreground
        ? [...away.reversed.skip(1), AppLifecycleState.resumed]
        : away;
    states.forEach(tester.binding.handleAppLifecycleStateChanged);
  }

  testWidgets('starts by itself once there is a household', (tester) async {
    await open(tester);
    await autoSync.setHousehold(null);
    expect(service.calls, isEmpty);

    await autoSync.setHousehold('home');
    await autoSync.setHousehold('home');
    expect(service.calls, ['start']);

    // Joining another one has to start again with its secret.
    await autoSync.setHousehold('other');
    expect(service.calls, ['start', 'start']);
  });

  testWidgets('keeps trying when it cannot start or be found', (tester) async {
    await open(tester);
    service.failures
        .addAll([SyncPhase.error, SyncPhase.discoveryUnavailable]);
    await autoSync.setHousehold('home');
    expect(service.calls, hasLength(1));

    await tester.pump(const Duration(seconds: 4));
    expect(service.calls, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    expect(service.calls, hasLength(2));
    // The second wait is longer.
    await tester.pump(const Duration(seconds: 9));
    expect(service.calls, hasLength(2));
    await tester.pump(const Duration(seconds: 1));
    expect(service.calls, hasLength(3));

    await tester.pump(const Duration(minutes: 10));
    expect(service.calls, hasLength(3));
  });

  testWidgets('rests in the background and starts as soon as it is back',
      (tester) async {
    await open(tester);
    service.failures.add(SyncPhase.error);
    await autoSync.setHousehold('home');
    setForeground(tester, foreground: false);
    await tester.pump(const Duration(minutes: 10));
    expect(service.calls, hasLength(1));

    setForeground(tester, foreground: true);
    await tester.pump();
    expect(service.calls, hasLength(2));
    expect(service.isRunning, isTrue);

    // When it kept running there is nothing to do.
    setForeground(tester, foreground: false);
    setForeground(tester, foreground: true);
    await tester.pump();
    expect(service.calls, hasLength(2));
  });
}
