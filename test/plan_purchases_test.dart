import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/data/plan_purchases.dart';
import 'package:no_se_que_hay_en_la_heladera/features/plans/data/plan_store.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/account_sync.dart';

const _offer = PlanOffer(kind: 'month', price: r'$ 1', amount: 1);

/// Keeps what was bought until it is finished, like the real one.
class _Store implements PlanStore {
  final _events = StreamController<StoreEvent>.broadcast();
  final List<String> unfinished = [];
  final List<String> tags = [];

  /// What happens when someone buys.
  StoreEventKind next = StoreEventKind.bought;

  @override
  Stream<StoreEvent> get events => _events.stream;

  @override
  Future<void> buy(
    BuildContext context,
    PlanOffer offer, {
    required String tag,
  }) async {
    tags.add(tag);
    String? token;
    if (next == StoreEventKind.bought) {
      unfinished.add(token = 'token ${tags.length}');
    }
    _events.add((kind: next, token: token));
  }

  @override
  Future<void> repeat() async {
    for (final token in unfinished) {
      _events.add((kind: StoreEventKind.bought, token: token));
    }
  }

  @override
  Future<void> finish(String token) async => unfinished.remove(token);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Account implements AccountSync {
  final _states = StreamController<AccountState>.broadcast();
  final List<String> bought = [];

  /// Thrown by the next requests, if any.
  Object? problem;

  @override
  AccountState state =
      const AccountState(email: 'ana@example.com', storeTag: 'tag');

  @override
  Stream<AccountState> get states => _states.stream;

  void tellSignedIn() => _states.add(state);

  @override
  Future<void> buy(String token) async {
    bought.add(token);
    await Future<void>.delayed(Duration.zero);
    if (problem case final problem?) throw problem;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Context implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Store store;
  late _Account account;
  late PlanPurchases purchases;
  late List<(PurchasePhase, String?)> seen;

  PlanPurchases open({Duration retry = const Duration(hours: 1)}) {
    final opened = PlanPurchases(store, account, firstRetry: retry);
    addTearDown(opened.dispose);
    opened.states.listen((state) => seen.add((state.phase, state.reason)));
    return purchases = opened;
  }

  Future<void> buy() async {
    await purchases.buy(_Context(), _offer);
    await pumpEventQueue();
  }

  setUp(() {
    store = _Store();
    account = _Account();
    seen = [];
    open();
  });

  test('what is bought goes to the server, and then it is finished', () async {
    await buy();
    expect(store.tags, ['tag']);
    expect(account.bought, ['token 1']);
    expect(store.unfinished, isEmpty);
    expect(seen, [
      (PurchasePhase.inStore, null),
      (PurchasePhase.confirming, null),
      (PurchasePhase.confirmed, null),
    ]);
  });

  test('what was not bought tells the server nothing', () async {
    for (final (next, phase, reason) in [
      (StoreEventKind.cancelled, PurchasePhase.idle, null),
      (StoreEventKind.pending, PurchasePhase.pending, null),
      (StoreEventKind.failed, PurchasePhase.problem, 'store_failed'),
    ]) {
      store.next = next;
      await buy();
      expect((purchases.state.phase, purchases.state.reason), (phase, reason));
    }
    expect(account.bought, isEmpty);

    // Nor does it open the store without knowing who buys.
    account.state = const AccountState(email: 'ana@example.com');
    await buy();
    expect(purchases.state.reason, 'no_store');
    expect(store.tags, hasLength(3));
  });

  test('without a connection it is told later, by itself', () async {
    await purchases.dispose();
    open(retry: const Duration(milliseconds: 5));
    account.problem = const SocketException('offline');
    await buy();
    expect(purchases.state.phase, PurchasePhase.confirming);
    expect(purchases.state.reason, 'offline');
    expect(store.unfinished, ['token 1']);

    account.problem = null;
    while (purchases.state.phase != PurchasePhase.confirmed) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(store.unfinished, isEmpty);
    expect(account.bought.toSet(), {'token 1'});
    // And not again after that.
    final times = account.bought.length;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(account.bought, hasLength(times));
  });

  test('even if the app was closed in between, or there was nobody signed in',
      () async {
    account.problem = const ServerRefusal(503, 'store_unavailable');
    await buy();
    expect(store.unfinished, ['token 1']);
    await purchases.dispose();

    seen.clear();
    open();
    account.problem = const ServerRefusal(401, 'session');
    await purchases.start();
    await pumpEventQueue();
    // Nobody asked for anything now, so there is nothing to complain about.
    expect(seen, isEmpty);
    expect(store.unfinished, ['token 1']);

    account
      ..problem = null
      ..tellSignedIn();
    await pumpEventQueue();
    expect(store.unfinished, isEmpty);
    expect(seen, [(PurchasePhase.confirmed, null)]);
  });

  test('what the server refuses is not finished, so the money goes back',
      () async {
    for (final (status, reason) in [
      (403, 'purchase_taken'),
      (409, 'plan_is_gift'),
    ]) {
      account.problem = ServerRefusal(status, reason);
      await buy();
      expect(purchases.state.phase, PurchasePhase.problem);
      expect(purchases.state.reason, reason);
    }
    expect(store.unfinished, hasLength(2));

    account.problem = const ServerRefusal(409, 'purchase_pending');
    await buy();
    expect(purchases.state.phase, PurchasePhase.pending);
  });

  test('the store can say it twice at once', () async {
    store.unfinished.add('token');
    await purchases.start();
    await purchases.start();
    await pumpEventQueue();
    expect(account.bought, ['token']);
  });
}
