import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../sync/data/account_sync.dart';
import 'plan_store.dart';

enum PurchasePhase {
  idle,

  /// The window of the store is open.
  inStore,

  /// The store says that the payment is on its way.
  pending,

  /// It is paid, and the server is being told. Until it answers, it is tried again.
  confirming,
  confirmed,

  /// It didn't work. [PurchaseState.reason] says why, in a word.
  problem,
}

class PurchaseState {
  const PurchaseState(this.phase, [this.reason]);

  final PurchasePhase phase;
  final String? reason;
}

/// Takes what is bought in the store to the server, which gives the plan.
///
/// A purchase is never lost: it isn't finished in the store until the server has
/// it, and until then the store says it again each time that the app opens.
class PlanPurchases {
  PlanPurchases(
    this._store,
    this._account, {
    Duration firstRetry = const Duration(seconds: 5),
    Duration longestRetry = const Duration(minutes: 5),
  })  : _firstRetry = firstRetry,
        _longestRetry = longestRetry {
    _events = _store.events.listen((event) => unawaited(_onEvent(event)));
    // It may be the account that something was bought for.
    _signedIn = _account.states
        .map((state) => state.email)
        .distinct()
        .where((email) => email != null)
        .listen((_) => unawaited(start()));
  }

  final PlanStore _store;
  final AccountSync _account;
  final Duration _firstRetry;
  final Duration _longestRetry;
  final _states = StreamController<PurchaseState>.broadcast();
  late final StreamSubscription<StoreEvent> _events;
  late final StreamSubscription<void> _signedIn;

  PurchaseState _state = const PurchaseState(PurchasePhase.idle);

  /// Whether someone is looking at what happens. What the store repeats by itself
  /// is not worth bothering them with a problem.
  bool _isAsked = false;
  final Set<String> _confirming = {};
  Timer? _again;
  late Duration _retry = _firstRetry;

  PurchaseState get state => _state;
  Stream<PurchaseState> get states => _states.stream;

  Future<List<PlanOffer>> offers() => _store.offers();
  Future<void> manage(BuildContext context) => _store.manage(context);

  /// Call it when the app opens.
  Future<void> start() => _store.repeat();

  Future<void> buy(BuildContext context, PlanOffer offer) async {
    final tag = _account.state.storeTag;
    if (tag == null) {
      _publish(PurchasePhase.problem, 'no_store');
      return;
    }
    _isAsked = true;
    _publish(PurchasePhase.inStore);
    try {
      await _store.buy(context, offer, tag: tag);
    } on Exception {
      _publish(PurchasePhase.problem, 'store_failed');
    }
  }

  Future<void> _onEvent(StoreEvent event) async {
    switch (event) {
      case (kind: StoreEventKind.bought, :final token?):
        await _confirm(token);
      case (kind: StoreEventKind.bought, token: _) ||
            (kind: StoreEventKind.failed, token: _):
        _publish(PurchasePhase.problem, 'store_failed');
      case (kind: StoreEventKind.pending, token: _):
        _publish(PurchasePhase.pending);
      case (kind: StoreEventKind.cancelled, token: _):
        _publish(PurchasePhase.idle);
    }
  }

  Future<void> _confirm(String token) async {
    // The store may say it again while the server is answering.
    if (!_confirming.add(token)) return;
    _again?.cancel();
    if (_isAsked) _publish(PurchasePhase.confirming);
    try {
      await _account.buy(token);
      await _store.finish(token);
      _retry = _firstRetry;
      _publish(PurchasePhase.confirmed);
      _isAsked = false;
    } on ServerRefusal catch (refusal) {
      if (refusal.reason == 'purchase_pending') {
        _publish(PurchasePhase.pending);
      } else if (refusal.isTemporary) {
        _tryAgain();
      } else if (_isAsked) {
        // It isn't finished, so that the store gives the money back.
        _publish(PurchasePhase.problem, refusal.reason);
      }
    } catch (_) {
      // No connection.
      _tryAgain();
    } finally {
      _confirming.remove(token);
    }
  }

  void _tryAgain() {
    if (_isAsked) _publish(PurchasePhase.confirming, 'offline');
    _again = Timer(_retry, () => unawaited(_store.repeat()));
    final doubled = _retry * 2;
    _retry = doubled > _longestRetry ? _longestRetry : doubled;
  }

  void _publish(PurchasePhase phase, [String? reason]) {
    _state = PurchaseState(phase, reason);
    if (!_states.isClosed) _states.add(_state);
  }

  Future<void> dispose() async {
    _again?.cancel();
    await _events.cancel();
    await _signedIn.cancel();
    await _states.close();
  }
}
