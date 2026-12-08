import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../groceries/domain/entities/product.dart';
import '../domain/entities/reminder_schedule.dart';

class ReminderNotificationOccurrence {
  const ReminderNotificationOccurrence({
    required this.id,
    required this.scheduleId,
    required this.scheduledAt,
    required this.title,
    required this.body,
  });

  final int id;
  final String scheduleId;
  final tz.TZDateTime scheduledAt;
  final String title;
  final String body;
}

class ReminderNotificationPlanner {
  static const titles = [
    'Hoy falta:',
    'Hay que comprar',
    'Si pasas por el super comprá',
  ];
  static const maxPendingNotifications = 60;
  static const _searchDays = 366 * 2;

  List<ReminderNotificationOccurrence> plan({
    required List<ReminderSchedule> reminders,
    required List<Product> products,
    required DateTime now,
    required tz.Location location,
  }) {
    if (reminders.isEmpty || products.isEmpty) return const [];

    final nowLocal = tz.TZDateTime.from(now, location);
    final firstMissingAt = products
        .map(_firstMissingAt)
        .reduce((first, next) => first < next ? first : next);
    final startAt = tz.TZDateTime.from(
      DateTime.fromMillisecondsSinceEpoch(firstMissingAt, isUtc: true),
      location,
    );
    final searchStart = startAt.isAfter(nowLocal) ? startAt : nowLocal;
    final proposed = <ReminderNotificationOccurrence>[];

    for (final reminder in reminders) {
      var scheduledForReminder = 0;
      for (var dayOffset = 0;
          dayOffset < _searchDays &&
              scheduledForReminder < maxPendingNotifications;
          dayOffset++) {
        final date = tz.TZDateTime(
          location,
          searchStart.year,
          searchStart.month,
          searchStart.day + dayOffset,
        );
        if (!reminder.includesWeekday(date.weekday)) continue;
        final scheduledAt = tz.TZDateTime(
          location,
          date.year,
          date.month,
          date.day,
          reminder.hour,
          reminder.minute,
        );
        if (!scheduledAt.isAfter(nowLocal) ||
            scheduledAt.isBefore(startAt)) {
          continue;
        }
        final missing = products
            .where((product) => product.needsBuyingAt(scheduledAt))
            .toList();
        if (missing.isEmpty) continue;

        final key =
            '${reminder.id}:${scheduledAt.millisecondsSinceEpoch}';
        final digest = sha256.convert(utf8.encode(key)).bytes;
        final idData = ByteData.sublistView(Uint8List.fromList(digest));
        var notificationId = idData.getUint32(0) & 0x7fffffff;
        while (proposed.any((entry) => entry.id == notificationId)) {
          notificationId = (notificationId + 1) & 0x7fffffff;
        }
        proposed.add(
          ReminderNotificationOccurrence(
            id: notificationId,
            scheduleId: reminder.id,
            scheduledAt: scheduledAt,
            title: titles[digest[4] % titles.length],
            body: missing.map((product) => product.name).join(', '),
          ),
        );
        scheduledForReminder++;
      }
    }

    proposed.sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
    return proposed.take(maxPendingNotifications).toList();
  }

  int _firstMissingAt(Product product) {
    final boughtAt = product.lastBoughtAt;
    if (boughtAt == null) return 0;
    final emptiedAt = product.lastEmptiedAt;
    if (emptiedAt != null && emptiedAt > boughtAt) return emptiedAt;
    return boughtAt + product.lastsDays * Duration.millisecondsPerDay;
  }
}
