import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/member.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/repositories/household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/pages/household_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/providers/household_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/domain/entities/reminder_schedule.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/domain/repositories/reminder_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/data/reminder_notification_scheduler.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/presentation/providers/reminder_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_service.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/providers/sync_providers.dart';

class _ReminderRepository implements ReminderRepository {
  final List<ReminderSchedule> reminders = [];

  @override
  Stream<List<ReminderSchedule>> watchReminders() =>
      Stream.value(List.unmodifiable(reminders));

  @override
  Future<void> saveReminder(ReminderSchedule reminder) async {
    reminders.removeWhere((item) => item.id == reminder.id);
    reminders.add(reminder);
  }

  @override
  Future<void> deleteReminder(String id) async {
    reminders.removeWhere((item) => item.id == id);
  }
}

class _ReminderScheduler implements ReminderNotificationScheduler {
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

class _HouseholdRepository implements HouseholdRepository {
  Household? household;
  String? joinedPayload;
  int invitesMade = 0;

  static final invitePayload = Uri(
    scheme: 'nsqhelh',
    host: 'household',
    queryParameters: {
      'v': '1',
      'id': 'home-id',
      'name': 'Casa',
      'secret': base64UrlEncode(List<int>.filled(32, 7)),
    },
  ).toString();

  @override
  Future<Household> createHousehold(String name, String myName) async {
    household = Household(id: 'home-id', name: name);
    return household!;
  }

  @override
  Future<Household?> current() async => household;

  @override
  Future<String> inviteQrPayload() async {
    invitesMade++;
    return invitePayload;
  }

  @override
  Future<void> joinFromQr(String payload, String myName) async {
    joinedPayload = payload;
    household = const Household(id: 'home-id', name: 'Casa');
  }

  @override
  Stream<List<Member>> watchMembers() => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('creates a household from the names dialog', (tester) async {
    final repository = _HouseholdRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(repository),
          currentHouseholdProvider.overrideWith((ref) => repository.current()),
          remindersProvider.overrideWith(
            (ref) => Stream.value(const <ReminderSchedule>[]),
          ),
        ],
        child: const MaterialApp(home: HouseholdPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Crear un hogar'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Nombre del hogar'), 'Casa');
    await tester.enterText(
        find.widgetWithText(TextField, 'Tu nombre'), 'Juani');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Casa'), findsOneWidget);
  });

  // The QR package doesn't let tests see what is in a code. What goes into it is
  // covered in household_invite_test.dart.
  testWidgets('shows a QR code made from the invite of the household',
      (tester) async {
    final repository = _HouseholdRepository()
      ..household = const Household(id: 'home-id', name: 'Casa');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(repository),
          currentHouseholdProvider.overrideWith((ref) => repository.current()),
          remindersProvider.overrideWith(
            (ref) => Stream.value(const <ReminderSchedule>[]),
          ),
        ],
        child: const MaterialApp(home: HouseholdPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Invitar a alguien'));
    await tester.pumpAndSettle();

    expect(find.byType(QrImageView), findsOneWidget);
    expect(repository.invitesMade, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creates a reminder with weekdays and a selected time',
      (tester) async {
    final householdRepository = _HouseholdRepository()
      ..household = const Household(id: 'home-id', name: 'Casa');
    final reminderRepository = _ReminderRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(householdRepository),
          currentHouseholdProvider
              .overrideWith((ref) => householdRepository.current()),
          reminderRepositoryProvider.overrideWithValue(reminderRepository),
          remindersProvider.overrideWith(
            (ref) => Stream.value(const <ReminderSchedule>[]),
          ),
          reminderNotificationSchedulerProvider.overrideWithValue(
            _ReminderScheduler(),
          ),
        ],
        child: const MaterialApp(home: HouseholdPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.scrollUntilVisible(find.text('Agregar recordatorio'), 300);
    await tester.tap(find.text('Agregar recordatorio'));
    await tester.pumpAndSettle();
    // It starts with the weekdays at seven in the evening.
    await tester.tap(find.text('Lunes'));
    await tester.tap(find.text('Domingo'));
    await tester.tap(find.byIcon(Icons.schedule));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '8');
    await tester.enterText(find.byType(TextFormField).last, '45');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(reminderRepository.reminders, hasLength(1));
    final reminder = reminderRepository.reminders.single;
    // A bit for each day, from Monday.
    expect(reminder.weekdays.toRadixString(2), '1011110');
    expect(reminder.timeLabel, '20:45');
    expect(tester.takeException(), isNull);
  });

  testWidgets('offers automatic sync with a manual IP fallback',
      (tester) async {
    final repository = _HouseholdRepository()
      ..household = const Household(id: 'home-id', name: 'Casa');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(repository),
          currentHouseholdProvider.overrideWith((ref) => repository.current()),
          remindersProvider.overrideWith(
            (ref) => Stream.value(const <ReminderSchedule>[]),
          ),
        ],
        child: const MaterialApp(home: HouseholdPage()),
      ),
    );
    await tester.pumpAndSettle();

    // There is nothing to turn on.
    expect(find.text('Activar este teléfono'), findsNothing);
    expect(find.text('Iniciando sincronización…'), findsOneWidget);
    expect(find.text('Sincronizar ahora'), findsOneWidget);
    expect(find.text('Opciones manuales'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('makes room for a keyboard only for its own fields',
      (tester) async {
    final repository = _HouseholdRepository()
      ..household = const Household(id: 'home-id', name: 'Casa');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(repository),
          currentHouseholdProvider.overrideWith((ref) => repository.current()),
          remindersProvider.overrideWith(
            (ref) => Stream.value(const <ReminderSchedule>[]),
          ),
        ],
        child: const MaterialApp(home: HouseholdPage()),
      ),
    );
    await tester.pumpAndSettle();
    double height() => tester.getSize(find.byType(ListView)).height;
    Future<void> keyboard(double size) async {
      tester.view.viewInsets = FakeViewPadding(bottom: size);
      await tester.pumpAndSettle();
    }

    addTearDown(tester.view.resetViewInsets);
    final whole = height();
    await keyboard(600);
    expect(height(), lessThan(whole));
    await keyboard(0);

    // Behind a window, it stays as it is.
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(HouseholdPage)),
        builder: (_) => const AlertDialog(content: TextField()),
      ),
    );
    await tester.pumpAndSettle();
    await keyboard(600);
    expect(
      tester.getSize(find.byType(ListView, skipOffstage: false)).height,
      whole,
    );
  });

  testWidgets('pasted invite requires household confirmation before joining',
      (tester) async {
    final repository = _HouseholdRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(repository),
          currentHouseholdProvider.overrideWith((ref) => repository.current()),
          remindersProvider.overrideWith(
            (ref) => Stream.value(const <ReminderSchedule>[]),
          ),
        ],
        child: const MaterialApp(home: HouseholdPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pegar invitación'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Invitación'),
      _HouseholdRepository.invitePayload,
    );
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Hogar: Casa'), findsOneWidget);
    expect(repository.joinedPayload, isNull);
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Nombre'), 'Juani');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(repository.joinedPayload, _HouseholdRepository.invitePayload);
  });

  testWidgets('opening an invite asks first, unless it is for this household',
      (tester) async {
    Future<void> open(_HouseholdRepository repository) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            householdRepositoryProvider.overrideWithValue(repository),
            currentHouseholdProvider
                .overrideWith((ref) => repository.current()),
            remindersProvider.overrideWith(
              (ref) => Stream.value(const <ReminderSchedule>[]),
            ),
          ],
          child: MaterialApp(
            home: HouseholdPage(
              invitePayload: _HouseholdRepository.invitePayload,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final elsewhere = _HouseholdRepository()
      ..household = const Household(id: 'another-id', name: 'Otra');
    await open(elsewhere);
    expect(find.text('Unirte a este hogar'), findsOneWidget);
    expect(elsewhere.joinedPayload, isNull);

    final here = _HouseholdRepository()
      ..household = const Household(id: 'home-id', name: 'Casa');
    await open(here);
    expect(find.text('Unirte a este hogar'), findsNothing);
    expect(find.widgetWithText(TextField, 'Nombre'), findsNothing);
    expect(here.joinedPayload, isNull);
  });

  testWidgets('says what the sync is doing', (tester) async {
    for (final (state, texts) in [
      (const SyncState(phase: SyncPhase.starting), ['Iniciando']),
      (const SyncState(phase: SyncPhase.searching), ['Buscando teléfonos']),
      (
        const SyncState(phase: SyncPhase.searching, message: 'Todavía nadie'),
        ['Todavía nadie'],
      ),
      (const SyncState(phase: SyncPhase.syncing), ['Sincronizando…']),
      (
        SyncState(
          phase: SyncPhase.synced,
          lastSyncedAt: DateTime(2026, 1, 1, 9, 5),
        ),
        ['Lista sincronizada', '9:05 AM'],
      ),
      (
        const SyncState(phase: SyncPhase.error, message: 'Algo falló'),
        ['Algo falló'],
      ),
      (
        const SyncState(phase: SyncPhase.discoveryUnavailable),
        ['Búsqueda automática no disponible'],
      ),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentHouseholdProvider.overrideWith(
              (ref) async => const Household(id: 'home-id', name: 'Casa'),
            ),
            syncStateProvider.overrideWith((ref) => Stream.value(state)),
            remindersProvider.overrideWith(
              (ref) => Stream.value(const <ReminderSchedule>[]),
            ),
          ],
          child: const MaterialApp(home: HouseholdPage()),
        ),
      );
      await tester.pumpAndSettle();
      for (final text in texts) {
        expect(find.textContaining(text), findsOneWidget, reason: text);
      }
    }
  });

  for (final household in [
    null,
    const Household(id: 'home-id', name: 'La casa de la abuela y los primos'),
  ]) {
    testWidgets(
        'fits narrow phones and large text '
        '${household == null ? 'without' : 'with'} a household',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentHouseholdProvider.overrideWith((ref) async => household),
            remindersProvider.overrideWith(
              (ref) => Stream.value(const [
                ReminderSchedule(id: 'a', weekdays: 127, hour: 19, minute: 30),
              ]),
            ),
          ],
          child: const MaterialApp(home: HouseholdPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Agregar recordatorio'), 300);
      await tester.pumpAndSettle();

      expect(find.text('19:30'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('its back button returns to the previous screen', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentHouseholdProvider.overrideWith((ref) async => null),
          remindersProvider.overrideWith(
            (ref) => Stream.value(const <ReminderSchedule>[]),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const HouseholdPage()),
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(find.text('abrir'), findsOneWidget);
    expect(find.text('Tu hogar'), findsNothing);
  });
}
