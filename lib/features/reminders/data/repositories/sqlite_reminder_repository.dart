import 'dart:async';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/database/app_database.dart';
import '../../domain/entities/reminder_schedule.dart';
import '../../domain/repositories/reminder_repository.dart';

class SqliteReminderRepository implements ReminderRepository {
  SqliteReminderRepository(this._appDatabase);

  final AppDatabase _appDatabase;
  static const _uuid = Uuid();

  @override
  Stream<List<ReminderSchedule>> watchReminders() async* {
    yield await _loadReminders();
    await for (final _ in _appDatabase.changes) {
      yield await _loadReminders();
    }
  }

  Future<List<ReminderSchedule>> _loadReminders() async {
    final rows = await _appDatabase.database.query(
      'reminder_schedule',
      orderBy: 'hour ASC, minute ASC',
    );
    return rows.map(ReminderSchedule.fromMap).toList();
  }

  @override
  Future<void> saveReminder(ReminderSchedule reminder) async {
    if (reminder.weekdays < 1 || reminder.weekdays > 127) {
      throw ArgumentError.value(reminder.weekdays, 'weekdays');
    }
    if (reminder.hour < 0 || reminder.hour > 23) {
      throw ArgumentError.value(reminder.hour, 'hour');
    }
    if (reminder.minute < 0 || reminder.minute > 59) {
      throw ArgumentError.value(reminder.minute, 'minute');
    }
    final id = reminder.id.isEmpty ? _uuid.v4() : reminder.id;
    await _appDatabase.database.insert(
      'reminder_schedule',
      {
        'id': id,
        'weekdays': reminder.weekdays,
        'hour': reminder.hour,
        'minute': reminder.minute,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _appDatabase.notifyChanged(local: false);
  }

  @override
  Future<void> deleteReminder(String id) async {
    await _appDatabase.database.delete(
      'reminder_schedule',
      where: 'id = ?',
      whereArgs: [id],
    );
    _appDatabase.notifyChanged(local: false);
  }
}
