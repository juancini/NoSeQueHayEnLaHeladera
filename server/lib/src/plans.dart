import 'package:sqflite_common/sqlite_api.dart';

import 'accounts.dart';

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

/// What an account has, and until when. A gift may have no end.
typedef Plan = ({PlanKind kind, DateTime? until, PlanState state});

/// Which accounts are covered. It is the account that pays, for its homes and for
/// everyone in them.
///
/// The phones are told, and never asked: a date that the phone could say, or a code
/// that unlocks something, could be copied.
class Plans {
  Plans(this._database, {DateTime Function() now = DateTime.now}) : _now = now;

  static const grace = Duration(days: 7);

  final Database _database;
  final DateTime Function() _now;

  Future<Plan?> of(SignedInAccount account) => _read(_database, account.id);

  /// Whether [accountId] can use what is paid, also during the days of grace.
  /// Inside a transaction, it has to be asked with it.
  Future<bool> covers(String accountId, [DatabaseExecutor? inside]) async {
    final plan = await _read(inside ?? _database, accountId);
    return plan != null && plan.state != PlanState.ended;
  }

  /// Without a [kind] it is left without a plan.
  Future<void> save(
    String accountId,
    PlanKind? kind, {
    DateTime? until,
    DatabaseExecutor? inside,
  }) =>
      (inside ?? _database).update(
        'account',
        {'plan': kind?.name, 'plan_until': until?.millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [accountId],
      );

  /// Without an end, and without touching a plan that is still good.
  Future<void> give(String accountId, [DatabaseExecutor? inside]) async {
    if (await covers(accountId, inside)) return;
    await save(accountId, PlanKind.gift, inside: inside);
  }

  Future<Plan?> _read(DatabaseExecutor database, String accountId) async {
    final rows = await database.query(
      'account',
      columns: ['plan', 'plan_until'],
      where: 'id = ?',
      whereArgs: [accountId],
    );
    final kind = PlanKind.values.asNameMap()[rows.firstOrNull?['plan']];
    if (kind == null) return null;
    final until = rows.first['plan_until'] as int?;
    if (until == null) {
      return (kind: kind, until: null, state: PlanState.active);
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
    );
  }
}
