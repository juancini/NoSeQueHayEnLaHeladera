import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/account/presentation/pages/account_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/account/presentation/widgets/account_entry.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/providers/grocery_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/member.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/providers/household_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/widgets/member_avatar.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/data/plan_purchases.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/presentation/providers/plan_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/account_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/server_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/providers/sync_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/presentation/providers/vault_providers.dart';

class _Account implements AccountSync {
  _Account(this.state);

  int asked = 0;

  @override
  final AccountState state;

  @override
  Future<bool> refresh() async {
    asked++;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Drawings implements DrawingImageStorage {
  @override
  Future<Uint8List?> read(String? imageSrc) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Purchases implements PlanPurchases {
  int managed = 0;

  @override
  Future<void> manage(BuildContext context) async => managed++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const ana = Member(id: 'a', name: 'Ana', isMe: true);
  const beto = Member(id: 'b', name: 'Beto');
  final end = DateTime(2027, 1, 31, 12);
  final last = DateTime(2027, 2, 7, 12);

  AccountState withPlan(ServerPlan? plan, {String? storeTag}) => AccountState(
        email: 'ana@example.com',
        homes: const [(id: 'home', name: 'Casa'), (id: 'b', name: 'Playa')],
        plan: plan,
        storeTag: storeTag,
      );

  Future<_Account> open(
    WidgetTester tester,
    AccountState state, {
    Widget page = const AccountPage(),
    List<Member> members = const [beto, ana],
    Size size = const Size(400, 1000),
    PlanPurchases? purchases,
    String householdId = 'home',
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = _Account(state);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountSyncProvider.overrideWithValue(account),
          accountStateProvider.overrideWith((ref) => Stream.value(state)),
          serverStateProvider.overrideWith(
            (ref) => Stream.value(
              const ServerState(ServerPhase.synced, hasOwner: true),
            ),
          ),
          // It has its own tests.
          vaultSyncProvider.overrideWithValue(null),
          planPurchasesProvider.overrideWithValue(purchases),
          drawingImageStorageProvider.overrideWithValue(_Drawings()),
          membersProvider.overrideWith((ref) => Stream.value(members)),
          currentHouseholdProvider.overrideWith(
            (ref) async => members.isEmpty
                ? null
                : Household(id: householdId, name: 'Casa'),
          ),
        ],
        child: MaterialApp(home: Scaffold(body: page)),
      ),
    );
    await tester.pumpAndSettle();
    return account;
  }

  testWidgets('the drawing is in the middle, with the account below',
      (tester) async {
    final account = await open(
      tester,
      withPlan(
        const ServerPlan(kind: 'gift', state: ServerPlanState.active),
      ),
    );
    expect(account.asked, 1);
    final avatar = tester.getRect(find.byType(MemberAvatar));
    expect(avatar.center.dx, 200);
    // Ana's, who uses this phone, and not the one of the first on the list.
    expect(
      tester.widget<MemberAvatar>(find.byType(MemberAvatar)).member.name,
      'Ana',
    );
    var above = avatar.bottom;
    for (final text in [
      'Ana',
      'ana@example.com',
      'Gratis, de regalo',
      'Casa, Playa (2 de 5)',
      'Cerrar sesión',
    ]) {
      final top = tester.getRect(find.text(text)).top;
      expect(top, greaterThan(above), reason: text);
      above = top;
    }

    await tester.tap(find.byType(MemberAvatar));
    await tester.pumpAndSettle();
    expect(find.text('Tu dibujo'), findsOneWidget);
  });

  testWidgets('the plan says until when, and what happens after',
      (tester) async {
    for (final (plan, summary, explanation) in [
      (null, 'Sin plan', 'código de activación'),
      (
        ServerPlan(kind: 'trial', state: ServerPlanState.active, until: end),
        'Prueba gratis, hasta el 31 de enero de 2027',
        null,
      ),
      (
        ServerPlan(
          kind: 'month',
          state: ServerPlanState.grace,
          until: end,
          graceUntil: last,
        ),
        'Mensual, venció el 31 de enero de 2027',
        'hasta el 7 de febrero de 2027',
      ),
      (
        ServerPlan(
          kind: 'year',
          state: ServerPlanState.ended,
          until: end,
          graceUntil: last,
        ),
        'Anual, venció el 31 de enero de 2027',
        'Las listas siguen en cada teléfono',
      ),
      (
        ServerPlan(kind: 'family', state: ServerPlanState.active, until: end),
        'Activo, hasta el 31 de enero de 2027',
        null,
      ),
    ]) {
      await open(tester, withPlan(plan));
      expect(find.text(summary), findsOneWidget);
      if (explanation != null) {
        expect(find.textContaining(explanation), findsOneWidget);
      }

      // Only what needs attention shows before going in.
      await open(tester, withPlan(plan), page: const AccountEntry());
      final needsAttention =
          plan != null && plan.state != ServerPlanState.active;
      expect(
        find.text(needsAttention ? summary : 'ana@example.com'),
        findsOneWidget,
      );
    }
  });

  testWidgets('what is paid says if it goes on, and where to change it',
      (tester) async {
    final purchases = _Purchases();
    for (final (kind, renews, summary, note) in [
      (
        'trial',
        true,
        'Prueba gratis, hasta el 31 de enero de 2027',
        'Después se empieza a cobrar',
      ),
      ('month', true, 'Mensual, se renueva el 31 de enero de 2027', null),
      (
        'year',
        false,
        'Anual, hasta el 31 de enero de 2027',
        'La cancelaste',
      ),
    ]) {
      await open(
        tester,
        withPlan(
          ServerPlan(
            kind: kind,
            state: ServerPlanState.active,
            until: end,
            renews: renews,
          ),
          storeTag: 'tag',
        ),
        purchases: purchases,
      );
      expect(find.text(summary), findsOneWidget);
      if (note != null) expect(find.textContaining(note), findsOneWidget);
      expect(find.text('Ver planes'), findsNothing);
      await tester.tap(find.text('Administrar mi suscripción'));
      await tester.pumpAndSettle();

      // Deleting the account doesn't stop the charges.
      await tester.tap(find.text('Eliminar mi cuenta'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('se va a seguir cobrando'),
        renews ? findsOneWidget : findsNothing,
      );
    }
    expect(purchases.managed, 3);

    // A gift has nothing to manage.
    await open(
      tester,
      withPlan(
        const ServerPlan(kind: 'gift', state: ServerPlanState.active),
        storeTag: 'tag',
      ),
      purchases: purchases,
    );
    expect(find.textContaining('No vence ni se cobra'), findsOneWidget);
    expect(find.text('Administrar mi suscripción'), findsNothing);
    expect(find.text('Ver planes'), findsNothing);
  });

  testWidgets('plans are offered to who may need one', (tester) async {
    final purchases = _Purchases();
    final ended = ServerPlan(
      kind: 'month',
      state: ServerPlanState.ended,
      until: end,
      graceUntil: last,
    );
    for (final (state, household, store, offers, note) in [
      (withPlan(null, storeTag: 'tag'), 'home', purchases, true, 'Con un plan'),
      (
        withPlan(null, storeTag: 'tag'),
        'of someone else',
        purchases,
        true,
        'No te hace falta',
      ),
      (withPlan(ended, storeTag: 'tag'), 'home', purchases, true, 'ya no se'),
      // The server, or this app, sells nothing.
      (withPlan(null), 'home', purchases, false, 'Todavía no se puede pagar'),
      (
        withPlan(null, storeTag: 'tag'),
        'home',
        null,
        false,
        'Todavía no se puede pagar',
      ),
    ]) {
      await open(tester, state, purchases: store, householdId: household);
      expect(
        find.text('Ver planes'),
        offers ? findsOneWidget : findsNothing,
      );
      expect(find.textContaining(note), findsOneWidget, reason: note);
    }
  });

  testWidgets('what is not known is not made up', (tester) async {
    // Without a connection only the email is known.
    await open(tester, const AccountState(email: 'ana@example.com'));
    expect(find.text('Se va a ver cuando haya conexión'), findsNWidgets(2));
    expect(find.textContaining('Sin plan'), findsNothing);

    await open(
      tester,
      const AccountState(email: 'ana@example.com', homes: []),
    );
    expect(find.text('Ninguno'), findsOneWidget);
  });

  testWidgets('without a household there is nobody to draw', (tester) async {
    await open(tester, withPlan(null), members: const []);
    expect(find.byType(MemberAvatar), findsNothing);
    expect(find.byIcon(Icons.draw), findsNothing);
    expect(find.text('ana@example.com'), findsOneWidget);
  });

  testWidgets('who has no account can still draw themselves', (tester) async {
    await open(tester, const AccountState(), page: const AccountEntry());
    expect(find.text('Tu dibujo y tu cuenta'), findsOneWidget);
    await tester.tap(find.text('Mi cuenta'));
    await tester.pumpAndSettle();
    expect(find.text('Tocá el círculo para dibujarte.'), findsOneWidget);
    expect(find.textContaining('no te hace falta una cuenta'), findsOneWidget);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final plan = ServerPlan(
      kind: 'month',
      state: ServerPlanState.grace,
      until: end,
      graceUntil: last,
    );
    for (final page in [const AccountPage(), const AccountEntry()]) {
      await open(
        tester,
        withPlan(plan),
        page: page,
        members: const [
          Member(
              id: 'a', name: 'Maximiliano Bartolomé de las Casas', isMe: true),
        ],
        size: const Size(320, 3000),
      );
      expect(tester.takeException(), isNull);
    }
  });
}
