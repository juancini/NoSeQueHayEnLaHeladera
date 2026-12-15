import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/core/database/app_database.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/data/repositories/sqlite_household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/data/repositories/sqlite_reminder_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/domain/entities/reminder_schedule.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_data_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temporaryDirectory;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('heladera-reminders-');
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('persists reminders locally without assigning sync sequence numbers',
      () async {
    final database = await AppDatabase.open(
      databasePath: '${temporaryDirectory.path}/reminders.sqlite',
    );
    addTearDown(database.close);
    // Without anything to share, sync would send nothing anyway.
    await SqliteHouseholdRepository(database).createHousehold('Casa', 'Ana');
    final sequence = await database.readLocalState('seq_counter');
    final repository = SqliteReminderRepository(database);
    var syncTriggered = false;
    final syncSubscription = database.localChanges.listen((_) {
      syncTriggered = true;
    });
    addTearDown(syncSubscription.cancel);

    await repository.saveReminder(
      const ReminderSchedule(
        id: 'weekday-evening',
        weekdays: 1 | (1 << 4),
        hour: 19,
        minute: 30,
      ),
    );

    final savedReminder = (await repository.watchReminders().first).single;
    expect(savedReminder.id, 'weekday-evening');
    expect(savedReminder.weekdays, 17);
    expect(savedReminder.hour, 19);
    expect(savedReminder.minute, 30);
    expect(await database.database.query('peer'), isEmpty);
    expect(await database.readLocalState('seq_counter'), sequence);
    final syncSnapshot = await SyncDataStore(database).snapshotAfter(0);
    expect(
      syncSnapshot.changes.map((change) => change['table']).toSet(),
      {'list', 'member'},
    );
    expect(syncTriggered, isFalse);

    await repository.deleteReminder('weekday-evening');
    expect(await repository.watchReminders().first, isEmpty);
  });

  test('rejects invalid reminder times and empty weekday selections', () async {
    final database = await AppDatabase.open(
      databasePath: '${temporaryDirectory.path}/invalid-reminders.sqlite',
    );
    addTearDown(database.close);
    final repository = SqliteReminderRepository(database);

    await expectLater(
      repository.saveReminder(
        const ReminderSchedule(
            id: 'bad-days', weekdays: 0, hour: 19, minute: 0),
      ),
      throwsArgumentError,
    );
    await expectLater(
      repository.saveReminder(
        const ReminderSchedule(
            id: 'bad-time', weekdays: 1, hour: 24, minute: 0),
      ),
      throwsArgumentError,
    );
  });
}
