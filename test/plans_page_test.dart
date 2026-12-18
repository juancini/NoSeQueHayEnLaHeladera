import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/core/widgets/cafe_button.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/data/plan_purchases.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/data/plan_store.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/data/pretend_store.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/presentation/pages/plans_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/presentation/providers/plan_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/account_sync.dart';

class _Account implements AccountSync {
  final List<String> bought = [];
  Object? problem;

  @override
  AccountState state =
      const AccountState(email: 'ana@example.com', storeTag: 'tag');

  @override
  Stream<AccountState> get states => const Stream.empty();

  @override
  Future<void> buy(String token) async {
    bought.add(token);
    if (problem case final problem?) throw problem;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The pretend one, with what a test wants it to sell.
class _Store extends PretendStore {
  List<PlanOffer>? selling;
  bool works = true;

  @override
  Future<List<PlanOffer>> offers() async {
    if (!works) throw TimeoutException('closed');
    return selling ?? await super.offers();
  }
}

void main() {
  late _Store store;
  late _Account account;
  late PlanPurchases purchases;

  /// Inside each test, so that everything goes with its clock.
  void start() {
    store = _Store();
    account = _Account();
    purchases = PlanPurchases(
      store,
      account,
      firstRetry: const Duration(days: 1),
    );
    addTearDown(() => unawaited(purchases.dispose()));
  }

  /// What the page returned, or `open` while it is open.
  late Object? result;

  Future<void> open(
    WidgetTester tester, {
    bool isCovered = false,
    bool offersCode = false,
    Size size = const Size(400, 1400),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    result = 'open';
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [planPurchasesProvider.overrideWithValue(purchases)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showPlans(
                context,
                purchases: purchases,
                isCovered: isCovered,
                offersCode: offersCode,
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('shows the prices of the store, and what the year saves',
      (tester) async {
    start();
    await open(tester);
    expect(find.text(r'$ 1.000 por mes'), findsOneWidget);
    expect(find.text(r'$ 10.800 por año'), findsOneWidget);
    expect(find.text('Anual · 10% menos'), findsOneWidget);
    expect(find.text('Mensual'), findsOneWidget);
    expect(find.text('Probar 7 días gratis'), findsNWidgets(2));
    expect(find.textContaining('Se renueva sola'), findsOneWidget);
    expect(find.textContaining('código de activación'), findsNothing);
    expect(find.textContaining('otra cuenta'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Anual · 10% menos')).dy,
      lessThan(tester.getTopLeft(find.text('Mensual')).dy),
    );

    // For who had their trial already, and a year that saves nothing.
    store.selling = const [
      PlanOffer(kind: 'month', price: 'US\$ 1', amount: 1),
      PlanOffer(kind: 'year', price: 'US\$ 12', amount: 12),
    ];
    await open(tester);
    expect(find.textContaining('gratis'), findsOneWidget);
    expect(find.text('Elegir'), findsNWidgets(2));
    expect(find.text('Anual'), findsOneWidget);
  });

  testWidgets('paying gives the plan and goes back', (tester) async {
    start();
    await open(tester);
    await tap(tester, find.text('Probar 7 días gratis').first);
    expect(find.text('Tienda de mentira'), findsOneWidget);
    await tap(tester, find.text('Pagar'));
    expect(account.bought.single, matches(r'^pretend:year:\d+:tag$'));
    expect(result, PlansResult.bought);
    expect(find.text('Planes'), findsNothing);
  });

  testWidgets('says what happened when it did not work', (tester) async {
    start();
    await open(tester);
    final try7 = find.text('Probar 7 días gratis').last;
    for (final (choice, text) in [
      ('Cancelar', null),
      ('Que falle', 'No se te cobró nada'),
      ('Pago en camino', 'El pago está en camino'),
    ]) {
      await tap(tester, try7);
      await tap(tester, find.text(choice));
      if (text != null) expect(find.textContaining(text), findsOneWidget);
      expect(result, 'open');
    }
    expect(account.bought, isEmpty);

    account.problem = const ServerRefusal(409, 'plan_is_gift');
    await tap(tester, try7);
    await tap(tester, find.text('Pagar'));
    expect(find.textContaining('plan gratis que no vence'), findsOneWidget);
    expect(result, 'open');
  });

  testWidgets('who paid without a connection is not asked to pay again',
      (tester) async {
    start();
    account.problem = TimeoutException('offline');
    await open(tester);
    await tap(tester, find.text('Probar 7 días gratis').first);
    await tap(tester, find.text('Pagar'));
    // Also after going out and coming back.
    for (var i = 0; i < 2; i++) {
      expect(find.textContaining('No hace falta que pagues'), findsOneWidget);
      final buttons = tester.widgetList<CafeButton>(
        find.widgetWithText(CafeButton, 'Probar 7 días gratis'),
      );
      expect(buttons.map((button) => button.onPressed), [null, null]);
      await open(tester);
    }
    account.problem = null;
    await purchases.start();
    await tester.pumpAndSettle();
    expect(account.bought.toSet(), hasLength(1));
    expect(purchases.state.phase, PurchasePhase.confirmed);
  });

  testWidgets('who is already covered is told before any price',
      (tester) async {
    start();
    await open(tester, isCovered: true);
    final told = find.textContaining('no tenés que pagar nada');
    expect(told, findsOneWidget);
    expect(
      tester.getTopLeft(told).dy,
      lessThan(tester.getTopLeft(find.textContaining(r'$').first).dy),
    );
  });

  testWidgets('a code can be used instead of paying', (tester) async {
    start();
    await open(tester, offersCode: true);
    await tap(tester, find.text('Tengo un código de activación'));
    expect(result, PlansResult.hasCode);
    await open(tester, offersCode: true);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('without prices it can be tried again', (tester) async {
    start();
    store.works = false;
    await open(tester);
    expect(find.text('No se ven los precios'), findsOneWidget);
    store.works = true;
    await tap(tester, find.text('Probar de nuevo'));
    expect(find.text(r'$ 1.000 por mes'), findsOneWidget);
    store.selling = const [];
    await open(tester);
    expect(find.text('No se ven los precios'), findsOneWidget);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    start();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(
      tester,
      isCovered: true,
      offersCode: true,
      size: const Size(320, 4000),
    );
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(320, 500);
    // The window of the pretend store, with the keyboard open.
    unawaited(
      purchases.buy(
        tester.element(find.text('Planes')),
        const PlanOffer(kind: 'year', price: r'$ 10.800', amount: 10800),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
