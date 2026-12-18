import 'package:sqflite_common/sqlite_api.dart';

import 'accounts.dart';
import 'central_database.dart';
import 'refusal.dart';
import 'store.dart';

enum PlanKind {
  /// Given by whoever runs the server, with the setup code or by hand.
  gift,
  trial,
  month,
  year,
}

enum PlanState {
  active,

  /// It ended, but there are some days to renew it before anything stops.
  grace,
  ended,
}

/// What an account has, and until when. A gift may have no end. [renews] is null
/// when nobody is paying for it.
typedef Plan = ({
  PlanKind kind,
  DateTime? until,
  PlanState state,
  bool? renews,
});

/// Which accounts are covered. It is the account that pays, for its homes and for
/// everyone in them.
///
/// The phones are told, and never asked: a date that the phone could say, or a code
/// that unlocks something, could be copied.
class Plans {
  Plans(
    this._database, {
    DateTime Function() now = DateTime.now,
    this.store,
  }) : _now = now;

  static const grace = Duration(days: 7);

  /// Renewals, cancellations and refunds are found out by asking again.
  static const _askEvery = Duration(days: 1);

  /// When it ended it may have been renewed just now.
  static const _askEveryWhenOver = Duration(hours: 1);
  static const _longestWait = Duration(seconds: 10);

  final Database _database;
  final DateTime Function() _now;

  /// Who charges. Without one nothing can be bought.
  final Store? store;

  /// How the store knows [accountId], without knowing who it is. It is said when
  /// buying, and comes back with the purchase.
  static String tagOf(String accountId) => fingerprint('store $accountId');

  Future<Plan?> of(SignedInAccount account) async {
    await _askStore(account.id);
    return _read(_database, account.id);
  }

  /// Whether [accountId] can use what is paid, also during the days of grace.
  /// Inside a transaction, it has to be asked with it.
  Future<bool> covers(String accountId, [DatabaseExecutor? inside]) async {
    // Nobody should have to wait for the store with the database taken.
    if (inside == null) await _askStore(accountId);
    final plan = await _read(inside ?? _database, accountId);
    return plan != null && plan.state != PlanState.ended;
  }

  /// By hand, so it no longer depends on what was bought. Without a [kind] it is
  /// left without a plan.
  Future<void> save(
    String accountId,
    PlanKind? kind, {
    DateTime? until,
    DatabaseExecutor? inside,
  }) =>
      (inside ?? _database).update(
        'account',
        {
          'plan': kind?.name,
          'plan_until': until?.millisecondsSinceEpoch,
          'plan_renews': null,
          'purchase_token': null,
        },
        where: 'id = ?',
        whereArgs: [accountId],
      );

  /// Gives [account] what was bought with [token], and then accepts it. If it is
  /// refused, the store gives the money back.
  Future<void> buy(SignedInAccount account, String token) async {
    final store = this.store ?? (throw const Refusal(503, 'no_store'));
    final StorePurchase? purchase;
    try {
      purchase = await store.check(token).timeout(_longestWait);
    } on Exception {
      throw const Refusal(503, 'store_unavailable');
    }
    if (purchase == null) throw const Refusal(403, 'purchase_unknown');
    if (purchase.tag != tagOf(account.id)) {
      throw const Refusal(403, 'purchase_taken');
    }
    final until = purchase.until;
    if (until == null) throw const Refusal(409, 'purchase_pending');
    if (!_now().isBefore(until.add(grace))) {
      throw const Refusal(403, 'purchase_ended');
    }

    final current = await _read(_database, account.id);
    if (current != null && current.until == null) {
      // They would pay for something that they have for ever.
      throw const Refusal(409, 'plan_is_gift');
    }
    final isOlder = current != null &&
        current.renews != null &&
        current.until!.isAfter(until);
    if (!isOlder) await _savePurchase(account.id, token, purchase);
    if (!purchase.isAccepted) await _accept(account.id, token);
  }

  /// Asks the store about what was bought, if it has been a while.
  Future<void> _askStore(String accountId) async {
    final store = this.store;
    if (store == null) return;
    final rows = await _database.query(
      'account',
      columns: ['purchase_token', 'plan_checked_at'],
      where: 'id = ? AND purchase_token IS NOT NULL',
      whereArgs: [accountId],
    );
    if (rows.isEmpty) return;
    final token = rows.first['purchase_token']! as String;
    final plan = await _read(_database, accountId);
    final wait =
        plan?.state == PlanState.active ? _askEvery : _askEveryWhenOver;
    final age = _millis - (rows.first['plan_checked_at'] as int? ?? 0);
    if (age < wait.inMilliseconds) return;
    // Before asking, so that all the phones of a home don't ask at once.
    await _update(accountId, token, {'plan_checked_at': _millis});
    try {
      final purchase = await store.check(token).timeout(_longestWait);
      // Not knowing it any more is no reason to take it away: it could be for
      // everyone at once, by a mistake in how the store is set up. Something that
      // was given back comes with the day that it ended.
      if (purchase != null && purchase.until != null) {
        await _savePurchase(accountId, token, purchase, onlyIfSame: true);
        if (!purchase.isAccepted) await _accept(accountId, token);
      }
    } on Exception {
      // What is known goes on being good, and there are days of grace after it.
    }
  }

  Future<void> _savePurchase(
    String accountId,
    String token,
    StorePurchase purchase, {
    bool onlyIfSame = false,
  }) {
    final values = {
      'plan': purchase.kind.name,
      'plan_until': purchase.until!.millisecondsSinceEpoch,
      'plan_renews': purchase.renews ? 1 : 0,
      'plan_checked_at': _millis,
      'purchase_token': token,
    };
    return onlyIfSame
        ? _update(accountId, token, values)
        : _database.update(
            'account',
            values,
            where: 'id = ?',
            whereArgs: [accountId],
          );
  }

  Future<void> _accept(String accountId, String token) async {
    try {
      await store!.accept(token).timeout(_longestWait);
    } on Exception {
      // The next time that someone in the home does something, it tries again.
      await _update(accountId, token, {'plan_checked_at': 0});
    }
  }

  /// Only if it still depends on [token]: it may have been changed by hand while
  /// the store was answering.
  Future<void> _update(
    String accountId,
    String token,
    Map<String, Object?> values,
  ) =>
      _database.update(
        'account',
        values,
        where: 'id = ? AND purchase_token = ?',
        whereArgs: [accountId, token],
      );

  int get _millis => _now().millisecondsSinceEpoch;

  /// Without an end, and without touching a plan that is still good.
  Future<void> give(String accountId, [DatabaseExecutor? inside]) async {
    if (await covers(accountId, inside)) return;
    await save(accountId, PlanKind.gift, inside: inside);
  }

  Future<Plan?> _read(DatabaseExecutor database, String accountId) async {
    final rows = await database.query(
      'account',
      columns: ['plan', 'plan_until', 'plan_renews'],
      where: 'id = ?',
      whereArgs: [accountId],
    );
    final kind = PlanKind.values.asNameMap()[rows.firstOrNull?['plan']];
    if (kind == null) return null;
    final until = rows.first['plan_until'] as int?;
    if (until == null) {
      return (kind: kind, until: null, state: PlanState.active, renews: null);
    }
    final end = DateTime.fromMillisecondsSinceEpoch(until);
    final now = _now();
    return (
      kind: kind,
      until: end,
      state: now.isBefore(end)
          ? PlanState.active
          : now.isBefore(end.add(grace))
              ? PlanState.grace
              : PlanState.ended,
      renews: switch (rows.first['plan_renews']) {
        null => null,
        final renews => renews == 1,
      },
    );
  }
}
