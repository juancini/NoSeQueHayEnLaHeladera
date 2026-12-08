import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/app_database.dart';
import '../../../groceries/presentation/providers/grocery_providers.dart';
import '../../data/reminder_notification_scheduler.dart';
import '../../data/repositories/sqlite_reminder_repository.dart';
import '../../domain/entities/reminder_schedule.dart';
import '../../domain/repositories/reminder_repository.dart';

final reminderRepositoryProvider = Provider<ReminderRepository>(
  (ref) => SqliteReminderRepository(ref.watch(appDatabaseProvider)),
);

final remindersProvider = StreamProvider<List<ReminderSchedule>>(
  (ref) => ref.watch(reminderRepositoryProvider).watchReminders(),
);

final reminderNotificationSchedulerProvider =
    Provider<ReminderNotificationScheduler>((ref) {
  final scheduler = ReminderNotificationScheduler(
    groceryRepository: ref.watch(groceryRepositoryProvider),
    reminderRepository: ref.watch(reminderRepositoryProvider),
  );
  ref.onDispose(scheduler.dispose);
  return scheduler;
});
