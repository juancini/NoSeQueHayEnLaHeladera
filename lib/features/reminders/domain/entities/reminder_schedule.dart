class ReminderSchedule {
  const ReminderSchedule({
    required this.id,
    required this.weekdays,
    required this.hour,
    required this.minute,
  });

  final String id;
  final int weekdays;
  final int hour;
  final int minute;

  bool includesWeekday(int weekday) =>
      weekdays & (1 << (weekday - 1)) != 0;

  String get timeLabel =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  factory ReminderSchedule.fromMap(Map<String, Object?> row) =>
      ReminderSchedule(
        id: row['id']! as String,
        weekdays: row['weekdays']! as int,
        hour: row['hour']! as int,
        minute: row['minute']! as int,
      );
}
