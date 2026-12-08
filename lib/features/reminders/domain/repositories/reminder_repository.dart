import '../entities/reminder_schedule.dart';

abstract interface class ReminderRepository {
  Stream<List<ReminderSchedule>> watchReminders();

  Future<void> saveReminder(ReminderSchedule reminder);

  Future<void> deleteReminder(String id);
}
