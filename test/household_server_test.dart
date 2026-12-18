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
import 'package:no_se_que_hay_en_la_heladera/features/plans/data/plan_store.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/data/pretend_store.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/presentation/providers/plan_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/domain/entities/reminder_schedule.dart';
import 'package:no_se_que_hay_en_la_heladera/features/reminders/presentation/providers/reminder_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/account_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/server_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_service.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/providers/sync_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/widgets/server_section.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/presentation/providers/vault_providers.dart';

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

class _Account implements AccountSync {
  _Account(this._server, this.state);

  final _Server _server;
  final _states = StreamController<AccountState>.broadcast();

  /// What it takes to go back to a home.
  final HouseholdInvite _home = _invite.withServerCode(_code);

  /// The homes that the server says it has, or null when it can't be reached.
  List<ServerHome>? homes = const [];
  bool hasVault = false;
  ServerPlan? plan;
  String? storeTag;

  @override
  AccountState state;

  @override
  Stream<AccountState> get states => _states.stream;

  void publish(AccountState next) => _states.add(state = next);

  Future<void> _ask(String call) async {
    _server.calls.add(call);
    // Long enough for the screen to show that it is waiting.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_server.problem case final problem?) throw problem;
  }

  @override
  Future<bool> refresh() async {
    if (!state.isSignedIn || homes == null) return false;
    publish(
      AccountState(
        email: state.email,
        homes: homes,
        hasVault: hasVault,
        plan: plan,
        storeTag: storeTag,
      ),
    );
    return true;
  }

  @override
  Future<void> requestCode(String email) => _ask('code to $email');

  @override
  Future<void> signIn({required String email, required String code}) async {
    await _ask('sign in $email $code');
    publish(AccountState(email: email, homes: homes));
  }

  @override
  Future<void> signOut() async {
    await _ask('sign out');
    publish(const AccountState());
  }

  @override
  Future<void> connectHome([String? setupCode]) async {
    await _ask('connect $setupCode');
    homes = const [(id: 'home', name: 'Casa')];
    await refresh();
    _server.publish(const ServerState(ServerPhase.synced));
  }

  @override
  Future<void> buy(String token) async {
    await _ask('buy');
    plan = const ServerPlan(
      kind: 'trial',
      state: ServerPlanState.active,
      renews: true,
    );
    await refresh();
  }

  @override
  Future<void> linkHome() async {
    await _ask('link');
    homes = const [(id: 'home', name: 'Casa')];
    await refresh();
  }

  @override
  Future<HouseholdInvite> returnTo(String homeId) async {
    await _ask('return to $homeId');
    return _home;
  }

  @override
  Future<void> delete() async {
    await _ask('delete');
    publish(const AccountState());
    _server.publish(const ServerState(ServerPhase.disconnected));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const home = Household(id: 'home', name: 'Casa');

  const signedIn = AccountState(email: 'ana@example.com', homes: []);
  const mine = [(id: 'home', name: 'Casa')];
  late _Account account;

  Future<(_Households, _Server)> open(
    WidgetTester tester, {
    Household? household = home,
    ServerState state = const ServerState(ServerPhase.disconnected),
    AccountState signedInAs = signedIn,
    List<ServerHome>? homes = const [],
    bool withServer = true,
    String? invitePayload,
    PlanStore? store,
  }) async {
    tester.view
      ..physicalSize = const Size(420, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final households = _Households(household);
    final server = _Server(households.calls, state);
    account = _Account(server, signedInAs)
      ..homes = homes
      ..plan = signedInAs.plan
      ..storeTag = signedInAs.storeTag;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(households),
          currentHouseholdProvider.overrideWith((ref) => households.current()),
          membersProvider.overrideWith((ref) => Stream.value(const [])),
          syncStateProvider.overrideWith((ref) => Stream.value(SyncState.idle)),
          serverSyncProvider.overrideWithValue(withServer ? server : null),
          accountSyncProvider.overrideWithValue(withServer ? account : null),
          // It has its own tests.
          vaultSyncProvider.overrideWithValue(null),
          planStoreProvider.overrideWithValue(store),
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
    expect(find.text('Mi cuenta'), findsNothing);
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

  testWidgets('with a plan there is no need for the setup code',
      (tester) async {
    final (_, server) = await open(
      tester,
      signedInAs: const AccountState(
        email: 'ana@example.com',
        homes: [],
        plan: ServerPlan(kind: 'year', state: ServerPlanState.grace),
      ),
    );
    await tap(tester, 'Conectar este hogar');
    expect(find.byType(AlertDialog), findsNothing);
    expect(server.calls, ['connect null']);

    await open(
      tester,
      signedInAs: const AccountState(
        email: 'ana@example.com',
        homes: [],
        plan: ServerPlan(kind: 'year', state: ServerPlanState.ended),
      ),
    );
    await tap(tester, 'Conectar este hogar');
    expect(find.text('Código de activación'), findsOneWidget);
  });

  testWidgets('where plans are sold, connecting offers them or a code',
      (tester) async {
    final (_, server) = await open(
      tester,
      signedInAs: const AccountState(
        email: 'ana@example.com',
        homes: [],
        storeTag: 'tag',
      ),
      store: PretendStore(),
    );
    await tap(tester, 'Conectar este hogar');
    expect(find.text('Planes'), findsOneWidget);
    await tap(tester, 'Tengo un código de activación');
    expect(find.text('Código de activación'), findsOneWidget);
    await tap(tester, 'Cancelar');
    expect(server.calls, isEmpty);

    // Once it is paid there is nothing else to ask.
    await tap(tester, 'Conectar este hogar');
    await tester.tap(find.text('Probar 7 días gratis').first);
    await tester.pumpAndSettle();
    await tap(tester, 'Pagar');
    expect(server.calls, ['buy', 'connect null']);
    expect(find.text('Lista sincronizada'), findsOneWidget);
  });

  testWidgets('connecting the household asks first whose it will be',
      (tester) async {
    final (_, server) =
        await open(tester, signedInAs: const AccountState());
    await tap(tester, 'Conectar este hogar');
    await tap(tester, 'Mandar código');
    expect(server.calls, isEmpty);
    server.problem = const ServerRefusal(400, 'email');
    await tester.enterText(find.byType(TextField), 'ana');
    await tap(tester, 'Mandar código');
    expect(find.textContaining('bien escrito'), findsOneWidget);
    server.problem = null;
    await tester.enterText(find.byType(TextField), ' ana@example.com ');
    await tester.pump();
    expect(find.textContaining('bien escrito'), findsNothing);
    await tap(tester, 'Mandar código');
    expect(find.textContaining('a ana@example.com'), findsOneWidget);

    server.problem = const ServerRefusal(403, 'sign_in_code');
    await tester.enterText(find.byType(TextField), '000000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('Ese código no sirve'), findsOneWidget);
    // It can be typed again without touching anything.
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
    server.problem = null;
    await tester.enterText(find.byType(TextField), '12 34 56');
    await tap(tester, 'Entrar');
    expect(find.text('Código de activación'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'bien');
    await tap(tester, 'Conectar');

    expect(server.calls, [
      'code to ana',
      'code to ana@example.com',
      'sign in ana@example.com 000000',
      'sign in ana@example.com 123456',
      'connect bien',
    ]);
    expect(find.text('Lista sincronizada'), findsOneWidget);
    expect(find.text('ana@example.com'), findsOneWidget);
    await tap(tester, 'Mi cuenta');
    expect(find.text('Casa (1 de 5)'), findsOneWidget);
  });

  testWidgets('cancelling at any moment connects nothing', (tester) async {
    final (_, server) =
        await open(tester, signedInAs: const AccountState());
    await tap(tester, 'Conectar este hogar');
    await tap(tester, 'Cancelar');
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, 'Conectar este hogar');
    await tester.enterText(find.byType(TextField), 'ana@example.com');
    await tap(tester, 'Mandar código');
    // Touching outside by accident doesn't lose the code.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Revisá tu email'), findsOneWidget);
    await tap(tester, 'Cancelar');
    expect(find.byType(AlertDialog), findsNothing);
    expect(server.calls, ['code to ana@example.com']);
  });

  testWidgets('a code that was just sent can still be typed', (tester) async {
    final (_, server) =
        await open(tester, signedInAs: const AccountState());
    server.problem = const ServerRefusal(429, 'code_wait');
    await tap(tester, 'Conectar este hogar');
    await tester.enterText(find.byType(TextField), 'ana@example.com');
    await tap(tester, 'Mandar código');
    expect(find.textContaining('hace menos de un minuto'), findsOneWidget);
    expect(find.text('Código de 6 números'), findsOneWidget);

    // Asking for another has to wait.
    await tap(tester, 'Mandar otro');
    expect(find.textContaining('hace menos de un minuto'), findsOneWidget);
    expect(find.textContaining('ya no sirve'), findsNothing);
    server.problem = null;
    await tester.enterText(find.byType(TextField), '1');
    await tap(tester, 'Mandar otro');
    expect(find.textContaining('El anterior ya no sirve'), findsOneWidget);
    expect(find.text('1'), findsNothing);

    await tap(tester, 'Cambiar email');
    expect(find.text('ana@example.com'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'eva@example.com');
    await tap(tester, 'Mandar código');
    expect(find.textContaining('a eva@example.com'), findsOneWidget);
  });

  testWidgets('a home already connected can be put in your name',
      (tester) async {
    final (_, server) = await open(
      tester,
      signedInAs: const AccountState(),
      state: const ServerState(ServerPhase.synced, hasOwner: false),
    );
    await tap(tester, 'Mi cuenta');
    await tap(tester, 'Entrar con mi email');
    await tester.enterText(find.byType(TextField), 'ana@example.com');
    await tap(tester, 'Mandar código');
    await tester.enterText(find.byType(TextField), '123456');
    await tap(tester, 'Entrar');
    expect(find.byType(AlertDialog), findsNothing);

    server.problem = const ServerRefusal(409, 'home_owned');
    await tap(tester, 'Ponerlo a mi nombre');
    expect(find.textContaining('a nombre de otra cuenta'), findsOneWidget);
    server.problem = null;
    await tap(tester, 'Ponerlo a mi nombre');
    expect(server.calls.last, 'link');
    expect(find.text('Casa (1 de 5)'), findsOneWidget);
    expect(find.text('Ponerlo a mi nombre'), findsNothing);
  });

  testWidgets('only offers what makes sense', (tester) async {
    const offline = AccountState(email: 'ana@example.com');
    const none = <ServerHome>[];
    for (final (name, state, who, homes, says, offersLink) in [
      (
        'not connected',
        const ServerState(ServerPhase.disconnected),
        signedIn,
        none,
        null,
        false,
      ),
      (
        'of nobody',
        const ServerState(ServerPhase.synced, hasOwner: false),
        signedIn,
        none,
        'no está a nombre de nadie',
        true,
      ),
      (
        'of someone else',
        const ServerState(ServerPhase.synced, hasOwner: true),
        signedIn,
        none,
        'a nombre de otra cuenta',
        false,
      ),
      (
        'mine',
        const ServerState(ServerPhase.synced, hasOwner: true),
        signedIn,
        mine,
        null,
        false,
      ),
      (
        'who knows',
        const ServerState(ServerPhase.retrying),
        offline,
        null,
        null,
        false,
      ),
    ]) {
      await open(tester, state: state, signedInAs: who, homes: homes);
      await tap(tester, 'Mi cuenta');
      expect(find.text('ana@example.com'), findsOneWidget, reason: name);
      expect(
        find.textContaining('Este hogar'),
        says == null ? findsNothing : findsOneWidget,
        reason: name,
      );
      if (says != null) expect(find.textContaining(says), findsOneWidget);
      expect(
        find.text('Ponerlo a mi nombre'),
        offersLink ? findsOneWidget : findsNothing,
        reason: name,
      );
    }

    // Nobody should think they need an account when they don't.
    for (final (hasOwner, text) in [
      (true, 'no te hace falta una cuenta'),
      (false, '¿Conectaste vos este hogar?'),
      (null, 'Solo necesita una cuenta quien conecta'),
    ]) {
      await open(
        tester,
        state: ServerState(ServerPhase.synced, hasOwner: hasOwner),
        signedInAs: const AccountState(),
      );
      await tap(tester, 'Mi cuenta');
      expect(find.textContaining(text), findsOneWidget);
    }

    // Also without a household, to be able to sign out or delete it.
    await open(tester, household: null);
    await tap(tester, 'Mi cuenta');
    await tap(tester, 'Cerrar sesión');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Mi cuenta'), findsNothing);
  });

  testWidgets('a new phone can bring a home back', (tester) async {
    final (households, server) = await open(
      tester,
      household: null,
      signedInAs: const AccountState(),
      homes: [(id: 'other', name: 'Playa'), ...mine],
    );
    await tap(tester, 'Ya tengo una cuenta');
    await tester.enterText(find.byType(TextField), 'ana@example.com');
    await tap(tester, 'Mandar código');
    await tester.enterText(find.byType(TextField), '123456');
    await tap(tester, 'Entrar');
    expect(find.text('Playa'), findsOneWidget);
    expect(find.textContaining('Si habías guardado las privadas'), findsOneWidget);

    // Nothing happens until it has a name.
    await tap(tester, 'Casa');
    await tap(tester, 'Cancelar');
    expect(households.household, isNull);
    expect(server.calls, hasLength(2));

    // The second time it already knows who it is.
    await tap(tester, 'Ya tengo una cuenta');
    await tap(tester, 'Casa');
    await tester.enterText(find.byType(TextField), 'Ana');
    await tap(tester, 'Continuar');
    expect(server.calls.skip(2), [
      'return to home',
      'join household',
      'join server $_code',
    ]);
    expect(find.textContaining('Volviste a Casa'), findsOneWidget);
    expect(find.text('Ya tengo una cuenta'), findsNothing);
  });

  testWidgets('bringing a home back says what is wrong', (tester) async {
    Future<void> expectText(String text) async {
      expect(find.textContaining(text), findsOneWidget, reason: text);
      ScaffoldMessenger.of(tester.element(find.byType(HouseholdPage)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }

    final (households, server) = await open(tester, household: null);
    await tap(tester, 'Ya tengo una cuenta');
    await expectText('No hay hogares a nombre de ana@example.com');

    account.homes = null;
    await tap(tester, 'Ya tengo una cuenta');
    await expectText('No se pudo conectar');

    account.homes = mine;
    server.problem = const ServerRefusal(404, 'home_unknown');
    await tap(tester, 'Ya tengo una cuenta');
    await tap(tester, 'Casa');
    await tester.enterText(find.byType(TextField), 'Ana');
    await tap(tester, 'Continuar');
    await expectText('ya no está a tu nombre');
    expect(households.household, isNull);

    await open(tester, household: null, withServer: false);
    expect(find.text('Ya tengo una cuenta'), findsNothing);
  });

  testWidgets('a session that ended says so', (tester) async {
    await open(
      tester,
      signedInAs: const AccountState(reason: 'session'),
    );
    // Without having to go in.
    expect(find.textContaining('Volvé a entrar'), findsOneWidget);
    await tap(tester, 'Mi cuenta');
    expect(find.textContaining('Volvé a entrar'), findsOneWidget);
    expect(find.text('Entrar con mi email'), findsOneWidget);
  });

  testWidgets('deleting the account says what it takes with it',
      (tester) async {
    final (_, server) = await open(
      tester,
      state: const ServerState(ServerPhase.synced),
      homes: [...mine, (id: 'other', name: 'Playa')],
    );
    await tap(tester, 'Mi cuenta');
    await tap(tester, 'Eliminar mi cuenta');
    expect(find.textContaining('estos hogares: Casa, Playa.'), findsOneWidget);
    expect(find.textContaining('Tu plan se pierde'), findsNothing);
    await tap(tester, 'Cancelar');
    expect(server.calls, isEmpty);

    // Without knowing which ones there are, it doesn't.
    account.homes = null;
    await tap(tester, 'Eliminar mi cuenta');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('No se pudo conectar'), findsOneWidget);

    account
      ..homes = mine
      ..hasVault = true
      ..plan = const ServerPlan(kind: 'gift', state: ServerPlanState.active);
    await tap(tester, 'Eliminar mi cuenta');
    expect(find.textContaining('Tu plan se pierde'), findsOneWidget);
    expect(find.textContaining('las listas privadas que'), findsOneWidget);
    await tap(tester, 'Cancelar');

    account
      ..homes = const []
      ..hasVault = false;
    await tap(tester, 'Eliminar mi cuenta');
    expect(find.textContaining('listas privadas'), findsNothing);
    expect(find.textContaining('No hay hogares a tu nombre'), findsOneWidget);
    await tap(tester, 'Eliminar');
    expect(server.calls, ['delete']);
    expect(find.text('Entrar con mi email'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Conectar este hogar'), findsOneWidget);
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
      tester.view.physicalSize = const Size(320, 4800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Sincronización automágica'), findsOneWidget);
      expect(find.text('Mi cuenta'), findsOneWidget);
    }
  });

  testWidgets('signing in fits too', (tester) async {
    final (_, server) = await open(
      tester,
      signedInAs: const AccountState(),
      state: const ServerState(ServerPhase.synced, hasOwner: false),
    );
    await tap(tester, 'Mi cuenta');
    await tap(tester, 'Entrar con mi email');
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    // With the keyboard open.
    tester.view.physicalSize = const Size(320, 420);
    await tester.enterText(find.byType(TextField), 'ana@example.com');
    await tap(tester, 'Mandar código');
    server.problem = const ServerRefusal(403, 'sign_in_code');
    await tester.enterText(find.byType(TextField), '123456');
    await tap(tester, 'Entrar');
    expect(find.textContaining('Ese código no sirve'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
