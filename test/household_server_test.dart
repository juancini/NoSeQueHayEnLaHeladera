import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household_invite.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/repositories/household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/pages/household_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/providers/household_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/domain/entities/reminder_schedule.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/presentation/providers/reminder_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/server_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_service.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/providers/sync_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/widgets/server_section.dart';

const _code = 'AbCdEfGhIjKlMnOpQrStUvWx';
final _invite = HouseholdInvite(
  householdId: 'home',
  householdName: 'Casa',
  secret: base64UrlEncode(List.filled(32, 7)),
);

class _Households implements HouseholdRepository {
  _Households(this.household);

  Household? household;
  final List<String> calls = [];

  @override
  Future<Household?> current() async => household;

  @override
  Future<String> inviteQrPayload() async => _invite.toPayload();

  @override
  Future<void> joinFromQr(String payload, String myName) async {
    calls.add('join household');
    household = const Household(id: 'home', name: 'Casa');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Server implements ServerSync {
  _Server(this.calls, this.state);

  final List<String> calls;
  final _states = StreamController<ServerState>.broadcast();

  /// Thrown by the next request, if any.
  Object? problem;
  ServerState afterJoining = const ServerState(ServerPhase.synced);
  String? code = _code;

  @override
  ServerState state;

  @override
  Stream<ServerState> get states => _states.stream;

  void publish(ServerState next) => _states.add(state = next);

  @override
  Future<void> createHome(String setupCode) async {
    calls.add('connect $setupCode');
    if (problem case final problem?) throw problem;
    publish(const ServerState(ServerPhase.synced));
  }

  @override
  Future<void> join(String code) async {
    calls.add('join server $code');
    publish(afterJoining);
  }

  @override
  Future<String?> createInvite() async {
    if (problem case final problem?) throw problem;
    return code;
  }

  @override
  Future<void> sync() async => calls.add('sync');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const home = Household(id: 'home', name: 'Casa');

  Future<(_Households, _Server)> open(
    WidgetTester tester, {
    Household? household = home,
    ServerState state = const ServerState(ServerPhase.disconnected),
    bool withServer = true,
    String? invitePayload,
  }) async {
    tester.view
      ..physicalSize = const Size(420, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final households = _Households(household);
    final server = _Server(households.calls, state);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(households),
          currentHouseholdProvider.overrideWith((ref) => households.current()),
          membersProvider.overrideWith((ref) => Stream.value(const [])),
          syncStateProvider.overrideWith((ref) => Stream.value(SyncState.idle)),
          serverSyncProvider.overrideWithValue(withServer ? server : null),
          remindersProvider.overrideWith(
            (ref) => Stream.value(const <ReminderSchedule>[]),
          ),
        ],
        child: MaterialApp(home: HouseholdPage(invitePayload: invitePayload)),
      ),
    );
    await tester.pumpAndSettle();
    return (households, server);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  /// The invite someone would paste in the other phone.
  Future<HouseholdInvite> copyInvite(WidgetTester tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tap(tester, 'Invitar a alguien');
    await tap(tester, 'Copiar');
    return HouseholdInvite.fromPayload(copied!);
  }

  testWidgets('without a server, nothing about it shows', (tester) async {
    await open(tester, withServer: false);
    expect(find.textContaining('automágica'), findsNothing);
    final invite = await copyInvite(tester);
    expect((invite.householdId, invite.serverCode), ('home', null));
    expect(find.text('Sincronización por wifi'), findsOneWidget);
  });

  testWidgets('the household is connected with the setup code', (tester) async {
    final (_, server) = await open(tester);
    server.problem = const ServerRefusal(403, 'setup_code');
    await tap(tester, 'Conectar este hogar');
    await tester.enterText(find.byType(TextField), 'mal');
    await tap(tester, 'Conectar');
    expect(find.textContaining('no es correcto'), findsOneWidget);
    expect(find.text('Conectar este hogar'), findsOneWidget);

    server.problem = null;
    await tap(tester, 'Conectar este hogar');
    await tester.enterText(find.byType(TextField), ' bien ');
    await tap(tester, 'Conectar');
    expect(server.calls, ['connect mal', 'connect bien']);
    expect(find.text('Lista sincronizada'), findsOneWidget);
    expect(find.text('Conectar este hogar'), findsNothing);

    // The wifi one has the same button.
    await tester.tap(
      find.descendant(
        of: find.byType(ServerSection),
        matching: find.text('Sincronizar ahora'),
      ),
    );
    await tester.pumpAndSettle();
    expect(server.calls.last, 'sync');
  });

  testWidgets('the setup code in the place of an invite says where it goes',
      (tester) async {
    for (final withServer in [true, false]) {
      final (households, _) =
          await open(tester, household: null, withServer: withServer);
      await tap(tester, 'Pegar invitación');
      await tester.enterText(find.byType(TextField), 'codigo-de-prueba-123');
      await tap(tester, 'Continuar');
      expect(find.textContaining('Eso no es una invitación'), findsOneWidget);
      expect(
        find.textContaining('en Conectar este hogar'),
        withServer ? findsOneWidget : findsNothing,
      );
      expect(find.textContaining('Exception'), findsNothing);

      // What was written is still there, and the right one works.
      expect(find.text('codigo-de-prueba-123'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' ${_invite.toPayload()}');
      await tester.pumpAndSettle();
      expect(find.textContaining('Eso no es una invitación'), findsNothing);
      await tap(tester, 'Continuar');
      expect(find.text('Unirte a este hogar'), findsOneWidget);
      expect(households.calls, isEmpty);
    }
  });

  testWidgets('an invite in the place of the setup code, too', (tester) async {
    final (_, server) = await open(tester);
    await tap(tester, 'Conectar este hogar');
    await tester.enterText(find.byType(TextField), _invite.toPayload());
    await tap(tester, 'Conectar');
    expect(find.textContaining('Eso es una invitación'), findsOneWidget);
    expect(server.calls, isEmpty);
  });

  testWidgets('scanning something else is explained', (tester) async {
    await open(tester, household: null, invitePayload: 'https://example.com');
    expect(find.textContaining('Eso no es una invitación'), findsOneWidget);
    expect(find.textContaining('Exception'), findsNothing);
  });

  testWidgets('says how it is going, and what to do', (tester) async {
    for (final (state, text) in [
      (const ServerState(ServerPhase.syncing), 'Sincronizando…'),
      (const ServerState(ServerPhase.retrying), 'Se vuelve a intentar sola'),
      (const ServerState(ServerPhase.refused, reason: 'clock'), 'La hora'),
      (const ServerState(ServerPhase.refused, reason: 'protocol'), 'Actualizá'),
      (
        const ServerState(ServerPhase.refused, reason: 'too_many_products'),
        'máximo de productos',
      ),
      (
        const ServerState(ServerPhase.refused, reason: 'no_space'),
        'máximo de espacio',
      ),
      (const ServerState(ServerPhase.refused, reason: 'home_full'), '20'),
      (const ServerState(ServerPhase.refused, reason: 'new'), '(new)'),
      (
        const ServerState(ServerPhase.disconnected, reason: 'key'),
        'Tu lista sigue acá',
      ),
      (
        const ServerState(ServerPhase.disconnected, reason: 'invite_used'),
        'ya no sirve',
      ),
      (
        ServerState(
          ServerPhase.synced,
          lastSyncedAt: DateTime(2026, 1, 1, 9, 5),
        ),
        '9:05 AM',
      ),
    ]) {
      await open(tester, state: state);
      expect(find.textContaining(text), findsWidgets, reason: text);
      expect(
        find.text('Conectar este hogar'),
        state.phase == ServerPhase.disconnected ? findsOneWidget : findsNothing,
        reason: text,
      );
    }
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    for (final state in [
      const ServerState(ServerPhase.disconnected, reason: 'key'),
      const ServerState(ServerPhase.refused, reason: 'no_space'),
    ]) {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, state: state);
      tester.view.physicalSize = const Size(320, 2400);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Sincronización automágica'), findsOneWidget);
    }
  });

  testWidgets('an invite also lets into the server', (tester) async {
    await open(tester, state: const ServerState(ServerPhase.synced));
    final invite = await copyInvite(tester);
    expect(
      (invite.householdId, invite.secret, invite.serverCode),
      ('home', _invite.secret, _code),
    );
  });

  testWidgets('without a connection, it says what the invite is good for',
      (tester) async {
    final (_, server) =
        await open(tester, state: const ServerState(ServerPhase.retrying));
    server.problem = TimeoutException('x');
    final invite = await copyInvite(tester);
    expect((invite.householdId, invite.serverCode), ('home', null));
    expect(find.textContaining('solo sirve'), findsOneWidget);
  });

  testWidgets('someone new joins the household and then the server',
      (tester) async {
    final (households, _) = await open(
      tester,
      household: null,
      invitePayload: _invite.withServerCode(_code).toPayload(),
    );
    await tap(tester, 'Continuar');
    await tester.enterText(find.widgetWithText(TextField, 'Nombre'), 'Beto');
    await tap(tester, 'Continuar');
    expect(households.calls, ['join household', 'join server $_code']);
    expect(find.textContaining('ya se sincroniza solo'), findsOneWidget);
  });

  testWidgets('someone already in the household only joins the server',
      (tester) async {
    for (final (after, text) in [
      (const ServerState(ServerPhase.synced), 'ya se sincroniza solo'),
      (const ServerState(ServerPhase.retrying), 'cuando haya conexión'),
      (
        const ServerState(ServerPhase.disconnected, reason: 'invite_expired'),
        'ya no sirve',
      ),
    ]) {
      final (households, server) = await open(tester);
      server.afterJoining = after;
      await tap(tester, 'Sumar este teléfono');
      await tap(tester, 'Pegar invitación');
      await tester.enterText(
        find.byType(TextField).last,
        _invite.withServerCode(_code).toPayload(),
      );
      await tap(tester, 'Continuar');
      expect(households.calls, ['join server $_code'], reason: text);
      expect(find.textContaining(text), findsWidgets, reason: text);
      expect(find.text('Unirte a este hogar'), findsNothing);
    }

    // An invite without a code, like the ones of older versions, does nothing.
    final (households, _) =
        await open(tester, invitePayload: _invite.toPayload());
    expect(households.calls, isEmpty);
  });
}
