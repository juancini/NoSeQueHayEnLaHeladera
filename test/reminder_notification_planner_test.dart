import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/product.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/data/reminder_notification_planner.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/domain/entities/reminder_schedule.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

void main() {
  late tz.Location location;
  late ReminderNotificationPlanner planner;

  setUpAll(() {
    tz_data.initializeTimeZones();
    location = tz.getLocation('UTC');
  });

  setUp(() {
    planner = ReminderNotificationPlanner();
  });

  test('plans on selected weekdays and formats missing products', () {
    final occurrences = planner.plan(
      reminders: [
        _reminder(weekdays: _day(1) | _day(5), hour: 19, minute: 0),
      ],
      products: [_product('milk', 'Leche'), _product('eggs', 'Huevos')],
      now: DateTime.utc(2026, 11, 2, 18, 30),
      location: location,
    );

    expect(occurrences, isNotEmpty);
    expect(
      occurrences.first.scheduledAt.millisecondsSinceEpoch,
      DateTime.utc(2026, 11, 2, 19).millisecondsSinceEpoch,
    );
    expect(
      occurrences.map((occurrence) => occurrence.scheduledAt.weekday).toSet(),
      {DateTime.monday, DateTime.friday},
    );
    expect(occurrences.first.body, 'Leche, Huevos');
    expect(ReminderNotificationPlanner.titles, contains(occurrences.first.title));
  });

  test('skips days before products become missing', () {
    final occurrences = planner.plan(
      reminders: [
        _reminder(weekdays: _day(1) | _day(2), hour: 19, minute: 0),
      ],
      products: [
        _product(
          'milk',
          'Leche',
          lastsDays: 1,
          lastBoughtAt: DateTime.utc(2026, 11, 2, 12).millisecondsSinceEpoch,
        ),
      ],
      now: DateTime.utc(2026, 11, 2, 13),
      location: location,
    );

    expect(occurrences, isNotEmpty);
    expect(
      occurrences.first.scheduledAt.millisecondsSinceEpoch,
      DateTime.utc(2026, 11, 3, 19).millisecondsSinceEpoch,
    );
  });

  test('keeps an occurrence title and identifier stable after replanning', () {
    final reminder = _reminder(weekdays: _day(1), hour: 19, minute: 0);
    final products = [_product('milk', 'Leche')];
    final firstPlan = planner.plan(
      reminders: [reminder],
      products: products,
      now: DateTime.utc(2026, 11, 2, 18),
      location: location,
    ).first;
    final secondPlan = planner.plan(
      reminders: [reminder],
      products: products,
      now: DateTime.utc(2026, 11, 2, 18, 30),
      location: location,
    ).first;

    expect(secondPlan.id, firstPlan.id);
    expect(secondPlan.title, firstPlan.title);
    expect(secondPlan.scheduledAt, firstPlan.scheduledAt);
  });

  test('omits available products from the notification body', () {
    final occurrences = planner.plan(
      reminders: [_reminder(weekdays: _day(1), hour: 19, minute: 0)],
      products: [
        _product('empty', 'Leche'),
        _product(
          'available',
          'Yogur',
          lastsDays: 5,
          lastBoughtAt: DateTime.utc(2026, 11, 2, 12).millisecondsSinceEpoch,
        ),
      ],
      now: DateTime.utc(2026, 11, 2, 18),
      location: location,
    );

    expect(occurrences.first.body, 'Leche');
  });

  test('plans no notification when nothing is going to be missing', () {
    List<ReminderNotificationOccurrence> plan({required bool restocks}) =>
        planner.plan(
          reminders: [_reminder(weekdays: 127, hour: 19, minute: 0)],
          products: [
            _product(
              'scarf',
              'Bufanda',
              lastBoughtAt:
                  DateTime.utc(2026, 11, 2, 12).millisecondsSinceEpoch,
              restocks: restocks,
            ),
          ],
          now: DateTime.utc(2026, 11, 2, 13),
          location: location,
        );

    expect(plan(restocks: true), isNotEmpty);
    // Something bought once never runs out.
    expect(plan(restocks: false), isEmpty);
  });

  test('plans no notification for an empty product list', () {
    expect(
      planner.plan(
        reminders: [_reminder(weekdays: 127, hour: 19, minute: 0)],
        products: const [],
        now: DateTime.utc(2026, 11, 2, 13),
        location: location,
      ),
      isEmpty,
    );
  });
}

int _day(int weekday) => 1 << (weekday - 1);

ReminderSchedule _reminder({
  required int weekdays,
  required int hour,
  required int minute,
}) =>
    ReminderSchedule(
      id: 'reminder',
      weekdays: weekdays,
      hour: hour,
      minute: minute,
    );

Product _product(
  String id,
  String name, {
  int lastsDays = 5,
  int? lastBoughtAt,
  bool restocks = true,
}) =>
    Product(
      id: id,
      name: name,
      lastsDays: lastsDays,
      lastBoughtAt: lastBoughtAt,
      restocks: restocks,
      updatedAt: 1,
      sequence: 1,
      lastWriterMemberId: 'member',
    );
