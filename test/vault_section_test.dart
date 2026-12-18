import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/entities/shopping_list.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/presentation/providers/list_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/account_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/providers/sync_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/vault_key.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/vault_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/presentation/providers/vault_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/presentation/widgets/vault_section.dart';

const _code = '000G-40R4-0M30-E209-185G-R38E-1YZ4';

class _Vault implements VaultSync {
  _Vault(this.state);

  final List<String> calls = [];
  final _states = StreamController<VaultState>.broadcast();

  /// Thrown by the next request, if any.
  Object? problem;
  int lists = 2;
  String? another;

  @override
  Future<String?> savedByAnother() async => another;

  @override
  VaultState state;

  @override
  Stream<VaultState> get states => _states.stream;

  Future<void> _ask(String call, VaultPhase after) async {
    calls.add(call);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (problem case final problem?) throw problem;
    _states.add(state = VaultState(after));
  }

  @override
  Future<void> turnOn({bool replace = false}) =>
      _ask(replace ? 'start over' : 'turn on', VaultPhase.saved);

  @override
  Future<void> unlock(String code) => _ask('unlock $code', VaultPhase.saved);

  @override
  Future<void> turnOff() => _ask('turn off', VaultPhase.off);

  @override
  Future<String?> get recoveryCode async => _code;

  @override
  Future<int> countLists() async => lists;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const covered = AccountState(
    email: 'ana@example.com',
    homes: [(id: 'home', name: 'Casa')],
    hasVault: false,
    plan: ServerPlan(kind: 'gift', state: ServerPlanState.active),
  );
  const withLists = AccountState(
    email: 'ana@example.com',
    homes: [],
    hasVault: true,
  );

  Future<_Vault> open(
    WidgetTester tester, {
    VaultState state = const VaultState(VaultPhase.off),
    AccountState account = covered,
    List<ShoppingList> lists = const [],
  }) async {
    tester.view
      ..physicalSize = const Size(420, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final vault = _Vault(state);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountStateProvider.overrideWith((ref) => Stream.value(account)),
          vaultSyncProvider.overrideWithValue(vault),
          listsProvider.overrideWith((ref) => Stream.value(lists)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: VaultSection(vault: vault)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return vault;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('saving them shows the code, to keep it', (tester) async {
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
    final vault = await open(tester);
    expect(find.textContaining('Solo están en este teléfono'), findsOneWidget);
    vault.problem = const ServerRefusal(403, 'vault_not_covered');
    await tap(tester, 'Guardar mis listas');
    expect(find.textContaining('necesita un plan activo'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    vault.problem = null;
    await tap(tester, 'Guardar mis listas');
    expect(find.text('Guardá este código'), findsOneWidget);
    expect(find.text(_code), findsOneWidget);
    expect(find.textContaining('si lo perdés'), findsOneWidget);
    // It isn't closed by accident.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text(_code), findsOneWidget);
    await tap(tester, 'Copiar');
    expect(copied, _code);
    await tap(tester, 'Ya lo guardé');

    expect(vault.calls, ['turn on', 'turn on']);
    expect(find.text('Guardadas en tu cuenta'), findsOneWidget);
    // And it can be seen again.
    expect(find.text(_code), findsNothing);
    await tap(tester, 'Ver mi código');
    expect(find.text(_code), findsOneWidget);
  });

  testWidgets('on a new phone they come back with the code', (tester) async {
    final vault = await open(tester, account: withLists);
    await tap(tester, 'Recuperar mis listas');
    for (final (problem, text) in [
      (const InvalidRecoveryCode(), 'no está bien escrito'),
      (const WrongVaultKey(), 'no es el de tus listas'),
      (const ServerRefusal(404, 'vault_empty'), 'Ya no hay listas'),
      (const FormatException(), 'Actualizá la app'),
      (TimeoutException(''), 'No se pudo conectar'),
    ]) {
      vault.problem = problem;
      await tester.enterText(find.byType(TextField), 'mal');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.textContaining(text), findsOneWidget, reason: text);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.focusNode.hasFocus, isTrue);
    }
    vault.problem = null;
    await tester.enterText(find.byType(TextField), ' $_code ');
    await tap(tester, 'Recuperar');
    expect(vault.calls.last, 'unlock $_code');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('ya están en este teléfono'), findsOneWidget);
    expect(find.text('Ver mi código'), findsOneWidget);
  });

  testWidgets('without the code, starting over says what it costs',
      (tester) async {
    final vault = await open(
      tester,
      account: withLists,
      state: const VaultState(VaultPhase.locked),
    );
    expect(find.textContaining('con un código nuevo'), findsOneWidget);
    for (final (count, text) in [
      (0, 'empezarías de cero'),
      (1, 'se guarda la que hay'),
      (3, 'se guardan las 3'),
    ]) {
      vault.lists = count;
      await tap(tester, 'No tengo el código');
      expect(find.textContaining(text), findsOneWidget);
      expect(find.textContaining('Se borran las que están'), findsOneWidget);
      await tap(tester, 'Cancelar');
    }
    expect(vault.calls, isEmpty);
    await tap(tester, 'No tengo el código');
    await tap(tester, 'Empezar de nuevo');
    expect(vault.calls, ['start over']);
    expect(find.text('Guardá este código'), findsOneWidget);
  });

  testWidgets('they can stop being saved, after a warning', (tester) async {
    final vault = await open(tester, state: const VaultState(VaultPhase.saved));
    await tap(tester, 'Dejar de guardarlas');
    expect(find.textContaining('no se pueden recuperar'), findsOneWidget);
    await tap(tester, 'Cancelar');
    expect(vault.calls, isEmpty);
    await tap(tester, 'Dejar de guardarlas');
    await tester.tap(find.text('Dejar de guardarlas').last);
    await tester.pumpAndSettle();
    expect(vault.calls, ['turn off']);
    expect(find.text('Guardar mis listas'), findsOneWidget);
  });

  testWidgets('says which lists go to which account', (tester) async {
    const lists = [
      ShoppingList(
        id: '1',
        householdId: 'home',
        name: 'Súper',
        color: ListColor.pink,
        restocks: true,
      ),
      ShoppingList(
        id: '2',
        householdId: null,
        name: 'Regalos',
        color: ListColor.mint,
        restocks: true,
      ),
    ];
    await open(tester, lists: lists);
    expect(
      find.text('En la cuenta ana@example.com se guardarían: Regalos.'),
      findsOneWidget,
    );
    await open(tester, lists: lists, account: withLists);
    expect(find.textContaining('con esas: Regalos.'), findsOneWidget);
    await open(tester);
    expect(find.textContaining('se guardarían'), findsNothing);
  });

  testWidgets('the lists of someone else are not saved without asking',
      (tester) async {
    for (final (account, button) in [
      (covered, 'Guardar mis listas'),
      (withLists, 'Recuperar mis listas'),
    ]) {
      final vault = await open(tester, account: account);
      vault.another = 'eva@example.com';
      await tap(tester, button);
      expect(find.text('¿Son tuyas?'), findsOneWidget);
      expect(find.textContaining('eva@example.com'), findsOneWidget);
      await tap(tester, 'Cancelar');
      expect(find.byType(AlertDialog), findsNothing);
      expect(vault.calls, isEmpty);

      await tap(tester, button);
      await tap(tester, 'Guardarlas en la mía');
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(vault.calls, account == covered ? ['turn on'] : isEmpty);
    }
  });

  testWidgets('only shows to who can use it, and says how it is going',
      (tester) async {
    for (final (account, shows) in [
      (const AccountState(), false),
      // Without a plan, nor anything saved.
      (const AccountState(email: 'ana@example.com', homes: []), false),
      (const AccountState(email: 'ana@example.com'), false),
      (covered, true),
      (withLists, true),
    ]) {
      await open(tester, account: account);
      expect(
        find.text('Mis listas privadas'),
        shows ? findsOneWidget : findsNothing,
      );
    }
    for (final (state, text) in [
      (const VaultState(VaultPhase.saving), 'Guardando…'),
      (const VaultState(VaultPhase.retrying), 'Se vuelve a intentar'),
      (
        const VaultState(VaultPhase.refused, reason: 'vault_full'),
        'ocupan demasiado',
      ),
      (const VaultState(VaultPhase.refused, reason: 'clock'), 'La hora'),
      (
        const VaultState(VaultPhase.off, reason: 'erased'),
        'desde otro teléfono',
      ),
    ]) {
      await open(tester, state: state);
      expect(find.textContaining(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final phase in VaultPhase.values) {
      await open(tester, state: VaultState(phase), account: withLists);
      tester.view.physicalSize = const Size(320, 500);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await open(tester, state: const VaultState(VaultPhase.saved));
    tester.view.physicalSize = const Size(320, 500);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ver mi código'));
    await tap(tester, 'Ver mi código');
    expect(find.text(_code), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
