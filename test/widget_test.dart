import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/app/app.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/providers/household_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/entities/shopping_list.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/presentation/providers/list_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/data/reminder_notification_scheduler.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/presentation/providers/reminder_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/server_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/providers/sync_providers.dart';

import 'fake_sync_service.dart';

void main() {
  testWidgets('renders the grocery screen', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          listsProvider
              .overrideWith((ref) => Stream.value(const <ShoppingList>[])),
          lastOpenListIdProvider.overrideWith((ref) async => null),
          currentHouseholdProvider.overrideWith((ref) async => null),
          reminderNotificationSchedulerProvider.overrideWithValue(
            _FakeReminderScheduler(),
          ),
        ],
        child: const HeladeraApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No se que hay en la heladerApp'), findsOneWidget);
    expect(find.textContaining('Creá o unite a un hogar'), findsOneWidget);
    final theme = Theme.of(
      tester.element(find.textContaining('Creá o unite a un hogar')),
    );
    expect(theme.textTheme.bodyMedium?.fontWeight, FontWeight.bold);
    expect(theme.textTheme.titleMedium?.fontWeight, FontWeight.bold);
    expect(theme.primaryTextTheme.bodyMedium?.fontWeight, FontWeight.bold);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the app starts syncing by itself when there is a household',
      (tester) async {
    expect(
      await _syncCallsWith(tester, const Household(id: 'home', name: 'Casa')),
      unorderedEquals(['start', 'server']),
    );
  });

  testWidgets('without an address there is no server', (tester) async {
    expect(
      await _syncCallsWith(
        tester,
        const Household(id: 'home', name: 'Casa'),
        server: false,
      ),
      ['start'],
    );
  });

  testWidgets('without a household there is nothing to sync', (tester) async {
    expect(await _syncCallsWith(tester, null), isEmpty);
  });
}

/// Opens the whole app and returns what it asked the sync to do.
Future<List<String>> _syncCallsWith(
  WidgetTester tester,
  Household? household, {
  bool server = true,
}) async {
  final sync = FakeSyncService();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        listsProvider
            .overrideWith((ref) => Stream.value(const <ShoppingList>[])),
        lastOpenListIdProvider.overrideWith((ref) async => null),
        currentHouseholdProvider.overrideWith((ref) async => household),
        syncServiceProvider.overrideWithValue(sync),
        if (server)
          serverSyncProvider.overrideWithValue(_FakeServerSync(sync.calls)),
        reminderNotificationSchedulerProvider
            .overrideWithValue(_FakeReminderScheduler()),
      ],
      child: const HeladeraApp(),
    ),
  );
  await tester.pumpAndSettle();
  return sync.calls;
}

class _FakeServerSync implements ServerSync {
  _FakeServerSync(this._calls);

  final List<String> _calls;

  @override
  Future<void> refresh() async => _calls.add('server');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeReminderScheduler implements ReminderNotificationScheduler {
  @override
  Future<void> start() async {}

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> refreshNow() async {}

  @override
  Future<void> dispose() async {}

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
